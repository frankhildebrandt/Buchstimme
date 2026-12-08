import AppKit
import SwiftUI

@main
private struct BuchstimmeMain {
    @MainActor
    static func main() async {
        guard CommandLine.arguments.dropFirst().first == "--mcp" else {
            BuchstimmeApp.main()
            return
        }

        AppPreferences.register()
        do {
            try await MCPServer.run()
        } catch {
            try? FileHandle.standardError.write(contentsOf: Data("Buchstimme MCP: \(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}

struct BuchstimmeApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: BuchstimmeAppDelegate
    @State private var model = EditorModel()
    @AppStorage(AppPreferences.Key.appLanguage) private var appLanguage = AppLanguage.german

    init() {
        AppPreferences.register()
    }

    var body: some Scene {
        Window("Buchstimme", id: "studio") {
            WorkspaceView(model: model)
                .environment(\.appLanguage, appLanguage)
                .environment(\.locale, appLanguage.locale)
                .frame(minWidth: 900, minHeight: 600)
                .task {
                    appDelegate.model = model
                    model.restore()
                }
                .onOpenURL { model.importBook($0) }
        }
        .defaultSize(width: 1_220, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
            StudioCommands(model: model, appLanguage: appLanguage)
        }
        Settings {
            SettingsView(model: model)
                .environment(\.appLanguage, appLanguage)
                .environment(\.locale, appLanguage.locale)
        }
    }
}

private struct StudioCommands: Commands {
    @Bindable var model: EditorModel
    let appLanguage: AppLanguage

    private var hasDraft: Bool { model.draft != nil }
    private var hasChapter: Bool { model.selectedChapter != nil }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(appLanguage.text("Buch öffnen …")) { model.chooseBook() }
                .keyboardShortcut("o")
                .disabled(model.isBusy)
            Button(appLanguage.text("Aus Apple Bücher importieren …")) { model.showsBooksLibrary = true }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(model.isBusy)
            Menu(appLanguage.text("Zuletzt bearbeitet")) {
                ForEach(model.recents) { recent in
                    Button(recent.title) { model.reopen(recent) }
                        .disabled(recent.id == model.draft?.id)
                }
            }
            .disabled(model.recents.isEmpty || model.isBusy)
            Divider()
            Button(appLanguage.text("Projekt schließen")) { model.closeProject() }
                .disabled(!hasDraft || model.isBusy)
        }
        CommandGroup(replacing: .importExport) {
            Button(appLanguage.text("Als M4B-Datei sichern …")) { model.chooseExport() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!model.canExport)
            Button(appLanguage.text("Zu Apple Bücher exportieren")) { model.exportToBooks() }
                .keyboardShortcut("e", modifiers: [.command, .shift, .option])
                .disabled(!model.canExport || !model.hasBooksApp)
            if let url = model.draft?.lastExport {
                Button(appLanguage.text("Letzten Export zu Apple Bücher hinzufügen")) { model.addToBooks(url) }
                    .disabled(!model.hasBooksApp)
            }
        }

        CommandGroup(after: .sidebar) {
            Button(appLanguage.text(model.showInspector ? "Inspektor ausblenden" : "Inspektor einblenden")) { model.showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!hasDraft)
            Divider()
            ForEach(Array(InspectorTab.allCases.enumerated()), id: \.element) { index, tab in
                Button(tab.label(in: appLanguage)) {
                    model.inspectorTab = tab
                    model.showInspector = true
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                .disabled(!hasDraft)
            }
            Divider()
        }

        CommandMenu(appLanguage.text("Kapitel")) {
            Button(appLanguage.text("Vorheriges Kapitel")) { model.selectAdjacentChapter(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(!hasDraft)
            Button(appLanguage.text("Nächstes Kapitel")) { model.selectAdjacentChapter(1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(!hasDraft)
            Divider()
            Button(appLanguage.text(model.selectedChapter?.included == false ? "Ins Hörbuch aufnehmen" : "Vom Hörbuch ausschließen")) {
                model.toggleIncluded()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(!hasChapter || model.isBusy)
            Button(appLanguage.text("Nach oben")) { if let id = model.selectedID { model.moveChapter(id, by: -1) } }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option, .shift])
                .disabled(!hasChapter || model.isBusy)
            Button(appLanguage.text("Nach unten")) { if let id = model.selectedID { model.moveChapter(id, by: 1) } }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option, .shift])
                .disabled(!hasChapter || model.isBusy)
            Divider()
            Button(appLanguage.text("Neues Kapitel")) { model.addChapter() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!hasDraft || model.isBusy)
            Button(appLanguage.text("Kapitel entfernen …")) { model.requestRemoveChapter() }
                .disabled(!hasChapter || model.isBusy)
        }

        CommandMenu(appLanguage.text("Hörbuch")) {
            Button(model.previewTitle(in: appLanguage)) { model.preview() }
                .keyboardShortcut("r")
                .disabled(!model.canPreview && !model.isPlaying)
            Button(appLanguage.text("Aufbereiten und einsprechen …")) { model.chooseExport(preparing: true) }
                .disabled(!model.canPrepareAndExport)
            Button(appLanguage.text("Nur Buch aufbereiten")) { model.prepareBook(automatically: true) }
                .disabled(!model.canPrepareBook)
            Button(appLanguage.text("Hörfassung prüfen …")) { model.reviewPreparation() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!model.canReviewPreparation)
            Divider()
            Button(appLanguage.text("Stimme als Standard sichern")) { model.saveVoiceAsDefault() }
                .disabled(!hasDraft)
            Divider()
            Button(appLanguage.text("Vorgang unterbrechen")) { model.cancel() }
                .keyboardShortcut(".")
                .disabled(!model.isBusy || model.activity?.cancelling == true)
        }
    }
}

final class BuchstimmeAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor weak var model: EditorModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        guard let activity = model.activity else {
            return model.saveNow() ? .terminateNow : .terminateCancel
        }
        if !activity.cancelling {
            let alert = NSAlert()
            alert.messageText = L10n.text("Buchstimme beenden?")
            let title = activity.title.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "…")))
            alert.informativeText = L10n.text("„%@“ läuft noch. Bereits gesprochene Abschnitte bleiben gespeichert und werden beim nächsten Export weiterverwendet.", title)
            alert.addButton(withTitle: L10n.text("Weiterarbeiten"))
            alert.addButton(withTitle: L10n.text("Beenden"))
            alert.buttons.last?.hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        Task {
            let saved = await model.finishOperationForTermination()
            sender.reply(toApplicationShouldTerminate: saved)
        }
        return .terminateLater
    }
}
