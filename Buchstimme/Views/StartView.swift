import AppKit
import SwiftUI

struct StartView: View {
    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var colorScheme

    let model: EditorModel
    let isFileDropTargeted: Bool

    private var accent: Color {
        colorScheme == .dark ? Color(red: 0.47, green: 0.82, blue: 0.76)
                             : Color(red: 0.07, green: 0.39, blue: 0.35)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                importActions
                recentProjects
            }
            .frame(maxWidth: 840)
            .padding(.horizontal, 44)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "book")
                        .font(.system(size: 35, weight: .medium))
                        .frame(width: 72, height: 72)
                    Image(systemName: "waveform")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(4)
                        .background(Color(red: 0.06, green: 0.35, blue: 0.32), in: RoundedRectangle(cornerRadius: 5))
                        .padding(9)
                }
                .foregroundStyle(.white)
                .background(Color(red: 0.06, green: 0.35, blue: 0.32).gradient, in: RoundedRectangle(cornerRadius: 17))
                .accessibilityHidden(true)

                Text("Buchstimme")
                    .font(.system(size: 40, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            SettingsLink {
                Label(appLanguage.text("Einstellungen"), systemImage: "gearshape")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help(appLanguage.text("Einstellungen …") + " (⌘,)")
        }
    }

    private var importActions: some View {
        HStack(spacing: 16) {
            importCard(
                title: appLanguage.text("Datei öffnen …"),
                detail: Book.Format.allCases.map(\.rawValue).joined(separator: ", "),
                icon: "doc.badge.plus",
                isPrimary: true
            ) { model.chooseBook() }
                .help(appLanguage.text("EPUB, PDF, Markdown oder DOCX hier ablegen") + " · ⌘O")

            importCard(
                title: appLanguage.text("Aus Apple Bücher …"),
                detail: appLanguage.text("EPUB oder PDF aus deiner Mediathek"),
                icon: "book"
            ) { model.showsBooksLibrary = true }
                .help(appLanguage.text("Buch aus der Apple-Bücher-Bibliothek importieren (⇧⌘O)"))
        }
        .disabled(model.isBusy)
    }

    private func importCard(title: String, detail: String, icon: String, isPrimary: Bool = false,
                            action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        let isTargeted = isPrimary && isFileDropTargeted && !model.isBusy
        let cardBorder = isPrimary ? accent.opacity(0.27) : border
        return Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(accent)
                    .frame(width: 38)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "arrow.right")
                    .font(.body.weight(.medium))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .leading)
            .contentShape(shape)
        }
        .buttonStyle(StartButtonStyle())
        .clipShape(shape)
        .background(isPrimary ? accent.opacity(isTargeted ? 0.24 : 0.13) : panelBackground, in: shape)
        .overlay {
            shape.strokeBorder(isTargeted ? accent : cardBorder, lineWidth: isTargeted ? 2 : 1)
                .allowsHitTesting(false)
        }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }

    private var recentProjects: some View {
        let shape = RoundedRectangle(cornerRadius: 13)
        return VStack(alignment: .leading, spacing: 10) {
            Text(appLanguage.text("Letzte Projekte"))
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            if model.recents.isEmpty {
                Text(appLanguage.text("Keine gespeicherten Projekte."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                    .background(panelBackground, in: shape)
                    .overlay { shape.strokeBorder(border) }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(model.recents) { project in
                        if project.id != model.recents.first?.id {
                            Divider().padding(.leading, 48)
                        }
                        recentRow(project)
                    }
                }
                .clipShape(shape)
                .background(panelBackground, in: shape)
                .overlay { shape.strokeBorder(border).allowsHitTesting(false) }
                .disabled(model.isBusy)
            }
        }
    }

    private func recentRow(_ project: RecentDraft) -> some View {
        Button { model.reopen(project) } label: {
            HStack(spacing: 12) {
                Image(systemName: project.format == .epub ? "book.closed" : "doc.text")
                    .font(.system(size: 16))
                    .foregroundStyle(accent)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(project.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let date = project.lastOpened {
                    Text(date, format: .relative(presentation: .named).locale(appLanguage.locale))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(StartButtonStyle())
    }

    private var panelBackground: Color { Color(nsColor: .controlBackgroundColor) }
    private var border: Color { Color.primary.opacity(0.13) }
}

private struct StartButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? 1 : 0.5)
            .background {
                if isEnabled && (isHovered || configuration.isPressed) {
                    Color.primary.opacity(configuration.isPressed ? 0.10 : 0.045)
                }
            }
            .onHover { isHovered = $0 }
    }
}
