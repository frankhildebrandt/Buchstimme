import Foundation

/// App-wide preferences shown in the Settings window.
enum AppPreferences {
    enum Key {
        static let restoreLastProject = "allgemein.letztesProjektOeffnen"
        static let notifyWhenDone = "allgemein.mitteilungNachExport"
        static let addToBooks = "export.zuAppleBuecher"
        static let exportFolder = "export.ordner"
        static let bitrate = "export.bitrate"
        static let voiceDefaults = "standard.stimme"
        static let outputDefaults = "standard.ausgabe"
        static let settingsTab = "einstellungen.bereich"
    }

    static let bitrates = [32_000, 48_000, 64_000]

    static func register(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            Key.restoreLastProject: true,
            Key.notifyWhenDone: true,
            Key.addToBooks: false,
            Key.bitrate: 48_000
        ])
    }

    static var restoreLastProject: Bool { UserDefaults.standard.bool(forKey: Key.restoreLastProject) }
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
        get { decode(VoiceSettings.self, forKey: Key.voiceDefaults) ?? VoiceSettings() }
        set {
            var stored = newValue
            stored.reference = nil
            stored.referenceText = ""
            stored.localCheckpoint = nil
            stored.language = .auto
            encode(stored, forKey: Key.voiceDefaults)
        }
    }

    static var outputDefaults: ExportSettings {
        get { decode(ExportSettings.self, forKey: Key.outputDefaults) ?? ExportSettings() }
        set { encode(newValue, forKey: Key.outputDefaults) }
    }

    static func resetVoiceDefaults() {
        UserDefaults.standard.removeObject(forKey: Key.voiceDefaults)
        UserDefaults.standard.removeObject(forKey: Key.outputDefaults)
    }

    private static func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func encode<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}

extension Draft {
    /// A new project that starts from the saved default voice and output settings.
    static func new(for book: Book) -> Draft {
        var draft = Draft(book: book)
        let language = draft.voice.language
        draft.voice = AppPreferences.voiceDefaults
        draft.voice.language = language
        draft.output = AppPreferences.outputDefaults
        return draft
    }
}

enum Formatting {
    /// Rough narration speed in UTF-8 bytes per second including pauses, used only for estimates.
    static let bytesPerSecond = 12.5

    static func listeningTime(forBytes bytes: Int) -> TimeInterval { Double(bytes) / bytesPerSecond }

    static func duration(_ seconds: TimeInterval, approximate: Bool = false) -> String {
        let total = max(0, Int(seconds.rounded()))
        let prefix = approximate ? "ca. " : ""
        if total < 60 { return approximate ? "unter 1 Min." : "\(total) Sek." }
        let minutes = (total + (approximate ? 30 : 0)) / 60
        if minutes < 60 { return "\(prefix)\(minutes) Min." }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(prefix)\(hours) Std." : "\(prefix)\(hours) Std. \(rest) Min."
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

    static func number(_ value: Int) -> String { value.formatted(.number) }

    static func decimal(_ value: Double, digits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
