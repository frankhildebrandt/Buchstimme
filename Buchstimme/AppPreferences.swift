import Foundation

/// App-wide preferences shown in the Settings window.
enum AppPreferences {
    enum Key {
        static let appLanguage = "allgemein.appSprache"
        static let restoreLastProject = "allgemein.letztesProjektOeffnen"
        static let notifyWhenDone = "allgemein.mitteilungNachExport"
        static let addToBooks = "export.zuAppleBuecher"
        static let exportFolder = "export.ordner"
        static let bitrate = "export.bitrate"
        static let voiceDefaults = "standard.stimme"
        static let outputDefaults = "standard.ausgabe"
        static let listeningDefaults = "standard.hoerfassung"
        static let migratedLastSettings = "standard.letzteEinstellungenUebernommen"
        static let settingsTab = "einstellungen.bereich"
    }

    static let bitrates = [32_000, 48_000, 64_000]
    static let projectsDirectory = URL.applicationSupportDirectory.appendingPathComponent("Buchstimme/Projekte", isDirectory: true)

    static func register(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            Key.restoreLastProject: true,
            Key.notifyWhenDone: true,
            Key.addToBooks: false,
            Key.bitrate: 48_000
        ])
    }

    static func shouldRestoreLastProject(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Key.restoreLastProject) as? Bool ?? true
    }
    static var notifyWhenDone: Bool { UserDefaults.standard.bool(forKey: Key.notifyWhenDone) }
    static var addToBooks: Bool { UserDefaults.standard.bool(forKey: Key.addToBooks) }

    static var bitrate: Int {
        let value = UserDefaults.standard.integer(forKey: Key.bitrate)
        return bitrates.contains(value) ? value : 48_000
    }

    static var defaultExportFolder: URL {
        URL.musicDirectory.appendingPathComponent("Buchstimme", isDirectory: true)
    }

    /// Folder for exports that go straight to Apple Books and the starting folder of the save panel.
    static var exportFolder: URL {
        get {
            guard let path = UserDefaults.standard.string(forKey: Key.exportFolder), !path.isEmpty else {
                return defaultExportFolder
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        set { UserDefaults.standard.set(newValue.path, forKey: Key.exportFolder) }
    }

    static func resetExportFolder() { UserDefaults.standard.removeObject(forKey: Key.exportFolder) }

    static var voiceDefaults: VoiceSettings {
        get { portableVoice(in: .standard) }
        set {
            let previous = storedVoice(in: .standard)
            var voice = newValue
            voice.language = previous.language
            voice.reference = previous.reference
            voice.referenceText = previous.referenceText
            voice.localCheckpoint = voice.model == previous.model ? previous.localCheckpoint : nil
            encode(voice, forKey: Key.voiceDefaults)
        }
    }

    static func storedVoice(in defaults: UserDefaults) -> VoiceSettings {
        decode(VoiceSettings.self, forKey: Key.voiceDefaults, in: defaults) ?? VoiceSettings()
    }

    static func portableVoice(in defaults: UserDefaults) -> VoiceSettings {
        // Non-project callers, including the MCP exporter, have no access to project-local reference audio.
        var voice = storedVoice(in: defaults)
        voice.language = .auto
        voice.reference = nil
        voice.referenceText = ""
        voice.localCheckpoint = nil
        return voice
    }

    static var outputDefaults: ExportSettings {
        get { decode(ExportSettings.self, forKey: Key.outputDefaults) ?? ExportSettings() }
        set { encode(newValue, forKey: Key.outputDefaults) }
    }

    static func decode<T: Decodable>(_ type: T.Type, forKey key: String, in defaults: UserDefaults = .standard) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func encode<T: Encodable>(_ value: T, forKey key: String, in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}

extension Draft {
    /// A new project that starts from the saved default voice and output settings.
    static func new(for book: Book, defaults: UserDefaults = .standard) -> Draft {
        var draft = Draft(book: book)
        let language = draft.voice.language
        draft.voice = AppPreferences.portableVoice(in: defaults)
        draft.voice.language = language
        draft.output = AppPreferences.decode(ExportSettings.self, forKey: AppPreferences.Key.outputDefaults, in: defaults) ?? ExportSettings()
        return draft
    }
}

enum Formatting {
    /// Rough narration speed in UTF-8 bytes per second including pauses, used only for estimates.
    static let bytesPerSecond = 12.5

    static func listeningTime(forBytes bytes: Int) -> TimeInterval { Double(bytes) / bytesPerSecond }

    static func duration(_ seconds: TimeInterval, approximate: Bool = false, language: AppLanguage = .current) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 {
            return approximate ? language.text("unter 1 Min.") : language.text("%@ Sek.", number(total, language: language))
        }
        let minutes = (total + (approximate ? 30 : 0)) / 60
        let rest = minutes % 60
        let minuteCount = number(rest, language: language)
        if minutes < 60 { return language.text(approximate ? "ca. %@ Min." : "%@ Min.", minuteCount) }
        let hourCount = number(minutes / 60, language: language)
        if rest == 0 { return language.text(approximate ? "ca. %@ Std." : "%@ Std.", hourCount) }
        return language.text(approximate ? "ca. %@ Std. %@ Min." : "%@ Std. %@ Min.", hourCount, minuteCount)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    static func number(_ value: Int, language: AppLanguage = .current) -> String {
        value.formatted(.number.locale(language.locale))
    }

    static func decimal(_ value: Double, digits: Int = 2, language: AppLanguage = .current) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(language.locale))
    }

    static func bytes(_ value: Int64, language: AppLanguage = .current) -> String {
        value.formatted(.byteCount(style: .file).locale(language.locale))
    }
}
