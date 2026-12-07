import AppKit
import SwiftUI

@main
struct BuchstimmeApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: BuchstimmeAppDelegate
    @State private var model = EditorModel()

    init() {
        AppPreferences.register()
    }

    var body: some Scene {
        Window("Buchstimme", id: "studio") {
            WorkspaceView(model: model)
                .frame(minWidth: 900, minHeight: 600)
                .task {
                    appDelegate.model = model
                    model.restore()
                }
                .onOpenURL { model.importBook($0) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.saveNow()
                }
        }
        .defaultSize(width: 1_220, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
            StudioCommands(model: model)
        }
        Settings {
            SettingsView(model: model)
        }
    }
}

private struct StudioCommands: Commands {
    @Bindable var model: EditorModel

    private var hasDraft: Bool { model.draft != nil }
    private var hasChapter: Bool { model.selectedChapter != nil }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Buch öffnen …") { model.chooseBook() }
                .keyboardShortcut("o")
                .disabled(model.isBusy)
            Button("Aus Apple Bücher importieren …") { model.showsBooksLibrary = true }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(model.isBusy)
            Menu("Zuletzt bearbeitet") {
                ForEach(model.recents) { recent in
                    Button(recent.title) { model.reopen(recent) }
                        .disabled(recent.id == model.draft?.id)
                }
            }
            .disabled(model.recents.isEmpty || model.isBusy)
            Divider()
            Button("Projekt schließen") { model.closeProject() }
                .disabled(!hasDraft || model.isBusy)
        }
        CommandGroup(replacing: .importExport) {
            Button("Als M4B-Datei sichern …") { model.chooseExport() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!model.canExport)
            Button("Zu Apple Bücher exportieren") { model.exportToBooks() }
                .keyboardShortcut("e", modifiers: [.command, .shift, .option])
                .disabled(!model.canExport || !model.hasBooksApp)
            if let url = model.draft?.lastExport {
                Button("Letzten Export zu Apple Bücher hinzufügen") { model.addToBooks(url) }
                    .disabled(!model.hasBooksApp)
            }
        }

        CommandGroup(after: .sidebar) {
            Button(model.showInspector ? "Inspektor ausblenden" : "Inspektor einblenden") { model.showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!hasDraft)
            Divider()
            ForEach(Array(InspectorTab.allCases.enumerated()), id: \.element) { index, tab in
                Button(tab.rawValue) {
                    model.inspectorTab = tab
                    model.showInspector = true
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                .disabled(!hasDraft)
            }
            Divider()
        }

        CommandMenu("Kapitel") {
            Button("Vorheriges Kapitel") { model.selectAdjacentChapter(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(!hasDraft)
            Button("Nächstes Kapitel") { model.selectAdjacentChapter(1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(!hasDraft)
            Divider()
            Button(model.selectedChapter?.included == false ? "Ins Hörbuch aufnehmen" : "Vom Hörbuch ausschließen") {
                model.toggleIncluded()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(!hasChapter || model.isBusy)
            Button("Nach oben") { if let id = model.selectedID { model.moveChapter(id, by: -1) } }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option, .shift])
                .disabled(!hasChapter || model.isBusy)
            Button("Nach unten") { if let id = model.selectedID { model.moveChapter(id, by: 1) } }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option, .shift])
                .disabled(!hasChapter || model.isBusy)
            Divider()
            Button("Neues Kapitel") { model.addChapter() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!hasDraft || model.isBusy)
            Button("Kapitel entfernen …") { model.requestRemoveChapter() }
                .disabled(!hasChapter || model.isBusy)
        }

        CommandMenu("Hörbuch") {
            Button(model.isPlaying ? "Hörprobe stoppen" : "Hörprobe") { model.preview() }
                .keyboardShortcut("r")
                .disabled(!model.canPreview && !model.isPlaying)
            Button("Hörfassung prüfen …") { model.reviewPreparation() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!model.canReviewPreparation)
            Divider()
            Button("Stimme als Standard sichern") { model.saveVoiceAsDefault() }
                .disabled(!hasDraft)
            Divider()
            Button("Vorgang unterbrechen") { model.cancel() }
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
        guard let model, let activity = model.activity, !activity.cancelling else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Buchstimme beenden?"
        alert.informativeText = "„\(activity.title.replacingOccurrences(of: " …", with: ""))“ läuft noch. Bereits gesprochene Abschnitte bleiben gespeichert und werden beim nächsten Export weiterverwendet."
        alert.addButton(withTitle: "Weiterarbeiten")
        alert.addButton(withTitle: "Beenden")
        alert.buttons.last?.hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        model.cancel()
        return .terminateNow
    }
}
