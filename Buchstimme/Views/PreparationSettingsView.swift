import SwiftUI

struct PreparationSettingsView: View {
    @Environment(\.appLanguage) private var appLanguage
    var body: some View {
        Form {
            Section {
                Text(appLanguage.text("Für „%@“ kannst du statt des lokalen Modells OpenAI oder Anthropic verwenden. Die Schlüssel liegen im macOS-Schlüsselbund.",
                                      ListeningMode.adapted.label(in: appLanguage)))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ProviderCredentials(provider: .openAI)
            ProviderCredentials(provider: .anthropic)
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ProviderCredentials: View {
    @Environment(\.appLanguage) private var appLanguage
    let provider: PreparationProvider
    @AppStorage private var preferredModel: String
    @State private var key = ""
    @State private var stored = false
    @State private var error: String?

    private let keychain = PreparationKeychain()

    init(provider: PreparationProvider) {
        self.provider = provider
        self._preferredModel = AppStorage(wrappedValue: "", provider.modelPreference)
    }

    var body: some View {
        Section(provider.label(in: appLanguage)) {
            TextField(appLanguage.text("Modell"), text: $preferredModel, prompt: Text(provider.defaultModel))
            SecureField(appLanguage.text(stored ? "Neuer API-Schlüssel" : "API-Schlüssel"), text: $key)
                .onSubmit(save)
            HStack {
                if stored {
                    Label(appLanguage.text("Im Schlüsselbund gespeichert"), systemImage: "lock")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if stored {
                    Button(appLanguage.text("Entfernen"), role: .destructive, action: remove)
                }
                Button(appLanguage.text("Schlüssel sichern"), action: save)
                    .disabled(key.trimmed.isEmpty)
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
        }
        .task { updateStatus() }
    }

    private func save() {
        guard !key.trimmed.isEmpty else { return }
        do {
            try keychain.save(key, for: provider)
            key = ""
            error = nil
            stored = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove() {
        do {
            try keychain.remove(provider)
            key = ""
            error = nil
            stored = false
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func updateStatus() {
        do {
            stored = try keychain.contains(provider)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
