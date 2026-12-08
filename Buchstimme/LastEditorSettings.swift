import Foundation

struct LastEditorSettings {
    let defaults: UserDefaults
    let projects: URL

    private struct Reading: Codable, Equatable {
        var mode = ListeningMode.original
        var provider = PreparationProvider.local
        var options = PreparationOptions()
    }

    private var reading: Reading {
        AppPreferences.decode(Reading.self, forKey: AppPreferences.Key.listeningDefaults, in: defaults) ?? Reading()
    }

    func migratePreviousInstallation(from recents: [UUID]) {
        guard !defaults.bool(forKey: AppPreferences.Key.migratedLastSettings) else { return }
        let needsVoice = defaults.object(forKey: AppPreferences.Key.voiceDefaults) == nil
        let needsReading = defaults.object(forKey: AppPreferences.Key.listeningDefaults) == nil
        if !recents.isEmpty && (needsVoice || needsReading) {
            // Only decode the fields used here, including for projects containing a large manuscript.
            struct PreviousProject: Decodable {
                struct Listening: Decodable {
                    let mode: ListeningMode
                    let provider: PreparationProvider
                    let storedOptions: PreparationOptions?
                }
                let id: UUID
                let voice: VoiceSettings
                let preparation: Listening?
            }
            for id in recents {
                let file = projects.appendingPathComponent(id.uuidString).appendingPathComponent("Projekt.json")
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                      let previous = try? JSONDecoder().decode(PreviousProject.self, from: data), previous.id == id else { continue }
                if needsVoice { rememberVoice(previous.voice, previous: nil, project: id) }
                if needsReading, let selection = previous.preparation {
                    let choice = Reading(mode: selection.mode, provider: selection.provider, options: selection.storedOptions ?? PreparationOptions())
                    AppPreferences.encode(choice, forKey: AppPreferences.Key.listeningDefaults, in: defaults)
                }
                break
            }
        }
        defaults.set(true, forKey: AppPreferences.Key.migratedLastSettings)
    }

    func newDraft(for book: Book) -> Draft {
        var draft = Draft.new(for: book, defaults: defaults)
        let detected = draft.voice.language
        draft.voice = AppPreferences.storedVoice(in: defaults)
        if draft.voice.language == .auto { draft.voice.language = detected }
        if let checkpoint = draft.voice.localCheckpoint, (try? checkpoint.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
            draft.voice.localCheckpoint = nil
        }
        if draft.voice.model != .clone || draft.voice.reference.map({ !install($0, in: draft.id) }) == true {
            draft.voice.reference = nil
            draft.voice.referenceText = ""
        }
        let choice = reading
        if choice != Reading() {
            draft.listening.mode = choice.mode
            draft.listening.provider = choice.provider
            draft.listening.options = choice.options
        }
        return draft
    }

    func rememberChanges(from previous: Draft?, to current: Draft?) {
        guard let previous, let current, previous.id == current.id else { return }
        if previous.voice != current.voice {
            rememberVoice(current.voice, previous: previous.voice, project: current.id)
        }
        let before = previous.listening
        let after = current.listening
        guard before.mode != after.mode || before.provider != after.provider || before.options != after.options else { return }
        var choice = reading
        if before.mode != after.mode { choice.mode = after.mode }
        if before.provider != after.provider { choice.provider = after.provider }
        if before.options.reviseText != after.options.reviseText { choice.options.reviseText = after.options.reviseText }
        if before.options.directions != after.options.directions { choice.options.directions = after.options.directions }
        AppPreferences.encode(choice, forKey: AppPreferences.Key.listeningDefaults, in: defaults)
    }

    func saveVoiceAndPauses(from draft: Draft) {
        rememberVoice(draft.voice, previous: nil, project: draft.id)
        AppPreferences.encode(draft.output, forKey: AppPreferences.Key.outputDefaults, in: defaults)
    }

    func resetVoiceAndPauses() {
        let reference = AppPreferences.storedVoice(in: defaults).reference
        defaults.removeObject(forKey: AppPreferences.Key.voiceDefaults)
        defaults.removeObject(forKey: AppPreferences.Key.outputDefaults)
        if let reference, let file = Self.file(reference, in: sampleDirectory) { try? FileManager.default.removeItem(at: file) }
    }

    private func rememberVoice(_ voice: VoiceSettings, previous: VoiceSettings?, project: UUID) {
        var saved = AppPreferences.storedVoice(in: defaults)
        let oldReference = saved.reference
        // Moving a slider in a historical project should not reselect that project's speaker or language.
        if previous?.model != voice.model || previous?.speaker != voice.speaker || previous?.instruction != voice.instruction ||
            previous?.design != voice.design || previous?.localCheckpoint != voice.localCheckpoint ||
            previous?.reference != voice.reference || previous?.referenceText != voice.referenceText {
            saved.model = voice.model
            saved.speaker = voice.speaker
            saved.instruction = voice.instruction
            saved.design = voice.design
            saved.localCheckpoint = voice.localCheckpoint
            if voice.model == .clone || voice.reference != previous?.reference || previous == nil {
                saved.reference = voice.reference.flatMap { cache($0, project: project, existing: oldReference) }
                saved.referenceText = saved.reference == nil ? "" : voice.referenceText
            }
        }
        if let previous, previous.language != voice.language { saved.language = voice.language }
        if previous?.temperature != voice.temperature { saved.temperature = voice.temperature }
        if previous?.topP != voice.topP { saved.topP = voice.topP }
        if previous?.topK != voice.topK { saved.topK = voice.topK }
        if previous?.repetitionPenalty != voice.repetitionPenalty { saved.repetitionPenalty = voice.repetitionPenalty }
        AppPreferences.encode(saved, forKey: AppPreferences.Key.voiceDefaults, in: defaults)
        if let oldReference, oldReference.file != saved.reference?.file, let file = Self.file(oldReference, in: sampleDirectory) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private var sampleDirectory: URL { projects.appendingPathComponent(".Stimmvorgabe", isDirectory: true) }

    /// Each project owns its copy, so deleting the original project keeps the last reference voice usable.
    private func cache(_ reference: ReferenceAudio, project: UUID, existing: ReferenceAudio?) -> ReferenceAudio? {
        if reference.file == existing?.file, let file = Self.file(reference, in: sampleDirectory),
           FileManager.default.fileExists(atPath: file.path) { return reference }
        guard let source = Self.file(reference, in: projects.appendingPathComponent(project.uuidString)),
              let data = try? Data(contentsOf: source, options: .mappedIfSafe) else { return nil }
        let filename = "Stimmprobe-" + data.sha256 + (source.pathExtension.isEmpty ? "" : "." + source.pathExtension)
        let destination = sampleDirectory.appendingPathComponent(filename)
        do {
            try FileManager.default.createDirectory(at: sampleDirectory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: destination.path) { try data.write(to: destination, options: .atomic) }
            return ReferenceAudio(file: filename, name: reference.name)
        } catch { return nil }
    }

    private func install(_ reference: ReferenceAudio, in id: UUID) -> Bool {
        let directory = projects.appendingPathComponent(id.uuidString)
        guard let source = Self.file(reference, in: sampleDirectory),
              let destination = Self.file(reference, in: directory) else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
            return true
        } catch { return false }
    }

    private static func file(_ reference: ReferenceAudio, in folder: URL) -> URL? {
        guard !reference.file.isEmpty, reference.file != ".", reference.file != "..", !reference.file.contains("/") else { return nil }
        let directory = folder.standardizedFileURL.resolvingSymlinksInPath()
        let url = directory.appendingPathComponent(reference.file).resolvingSymlinksInPath()
        return url.deletingLastPathComponent().path == directory.path ? url : nil
    }
}
