import AppKit
import SwiftUI

struct AppleBooksPicker: View {
    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.dismiss) private var dismiss
    @State private var library: AppleBooksLibrary?
    @State private var selection: URL?
    @State private var query = ""
    @State private var folder: URL?
    @State private var refresh = 0

    let onOpen: (LibraryTitle) -> Void

    private var results: [LibraryTitle] {
        let titles = library?.titles ?? []
        let search = query.trimmed
        guard !search.isEmpty else { return titles }
        return titles.filter { $0.title.localizedStandardContains(search) || $0.author.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label(appLanguage.text("Apple Bücher"), systemImage: "books.vertical")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button { refresh += 1 } label: {
                    Label(appLanguage.text("Aktualisieren"), systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .help(appLanguage.text("Bibliothek aktualisieren"))
                .disabled(library == nil)
                Button(appLanguage.text("Ordner wählen …"), action: chooseFolder)
            }
            TextField(appLanguage.text("Titel oder Autor suchen"), text: $query)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(appLanguage.text("Titel oder Autor suchen"))
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if library?.restricted == true && library?.titles.isEmpty == false {
                Text(appLanguage.text("macOS konnte den Zugriff auf einen Bibliotheksordner nicht gewähren."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(appLanguage.text("Abbrechen")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(appLanguage.text("Importieren")) {
                    if let title = results.first(where: { $0.id == selection }) { open(title) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!results.contains { $0.id == selection })
            }
        }
        .padding(18)
        .frame(width: 550, height: 430)
        .task(id: refresh) { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if library == nil {
            ProgressView(appLanguage.text("Bibliothek lesen …"))
        } else if library?.titles.isEmpty == true {
            ContentUnavailableView(
                appLanguage.text(library?.restricted == true ? "Bibliothek nicht lesbar" : "Keine verfügbaren Bücher"),
                systemImage: "books.vertical",
                description: Text(appLanguage.text(library?.restricted == true
                    ? "Wähle über „Ordner wählen …“ einen Ordner, für den macOS den Zugriff erlaubt."
                    : "Lade den Titel in Apple Bücher herunter. Angezeigt werden lesbare EPUB- und PDF-Dateien."))
            )
        } else if results.isEmpty {
            ContentUnavailableView(appLanguage.text("Keine Suchergebnisse"), systemImage: "magnifyingglass",
                                   description: Text(appLanguage.text("Keine Ergebnisse für „%@“.", query)))
        } else {
            List(results, selection: $selection) { title in
                HStack(spacing: 10) {
                    Image(systemName: title.format == .epub ? "book.closed" : "doc")
                        .foregroundStyle(.tint)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title.title)
                        if !title.author.isEmpty {
                            Text(title.author).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(title.format.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
                .tag(title.id)
                .help(title.url.lastPathComponent)
            }
            .contextMenu(forSelectionType: URL.self) { selected in
                if let title = results.first(where: { selected.contains($0.id) }) {
                    Button(appLanguage.text("Importieren")) { open(title) }
                }
            } primaryAction: { selected in
                if let title = results.first(where: { selected.contains($0.id) }) { open(title) }
            }
        }
    }

    private func load() async {
        selection = nil
        library = nil
        let locations = folder.map { [$0] } ?? AppleBooksLibrary.locations
        let scan = Task.detached(priority: .userInitiated) { try AppleBooksLibrary.read(locations) }
        do {
            let loaded = try await withTaskCancellationHandler {
                try await scan.value
            } onCancel: {
                scan.cancel()
            }
            try Task.checkCancellation()
            library = loaded
            selection = loaded.titles.first?.id
        } catch {
            // Closing the sheet or refreshing cancels the previous scan.
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder ?? AppleBooksLibrary.locations.first
        panel.prompt = appLanguage.text("Ordner lesen")
        panel.message = appLanguage.text("Wähle den Ordner mit den lokalen EPUB- und PDF-Dateien.")
        if panel.runModal() == .OK, let url = panel.url {
            folder = url
            refresh += 1
        }
    }

    private func open(_ title: LibraryTitle) {
        dismiss()
        onOpen(title)
    }
}
