import SwiftUI

/// Choose Apple Intelligence, or Claude / ChatGPT with your own API key.
struct AISettingsView: View {
    @AppStorage(AISettings.providerKey) private var providerRaw = AISettings.provider.rawValue
    private var provider: AIProvider { AIProvider(rawValue: providerRaw) ?? .anthropic }

    var body: some View {
        Form {
            Section {
                ForEach(AIProvider.allCases) { option in
                    Button { providerRaw = option.rawValue } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.symbol)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(color(for: option), in: .rect(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).foregroundStyle(.primary)
                                Text(option.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if option == provider {
                                Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Provider")
            } footer: {
                Text("A ChatGPT Plus or Claude Pro subscription doesn't include API access: you need an API key from the provider's developer console, and you pay the provider directly for what you use. AusVotes never sees your key or your questions. No key? Use the Ask in Claude / ChatGPT buttons on a policy instead.")
            }

            if provider.needsAPIKey {
                ProviderKeySection(provider: provider).id(provider)
            } else if let problem = OnDeviceAI.problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } else {
                Section {
                    Label("Apple Intelligence is ready. Questions are answered on this device and never leave it.",
                          systemImage: "checkmark.shield")
                        .foregroundStyle(.green)
                }
            }

            Section("What's sent") {
                Text(provider == .appleIntelligence
                     ? "Nothing leaves this device."
                     : "When you ask, the policy's public voting record and Hansard excerpts are sent to \(provider.company) (\(provider.title)) with your question. Nothing personal is sent.")
                    .font(.footnote)
                if provider.needsAPIKey {
                    ConsentToggle(provider: provider).id(provider)
                }
            }
        }
        .navigationTitle("AI Assistant")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func color(for p: AIProvider) -> Color {
        switch p {
        case .appleIntelligence: .indigo
        case .anthropic: .orange
        case .openAI: .teal
        }
    }
}

/// Allow or withdraw sending questions to Claude / ChatGPT (also asked the first time you ask).
private struct ConsentToggle: View {
    let provider: AIProvider
    @AppStorage private var allowed: Bool

    init(provider: AIProvider) {
        self.provider = provider
        _allowed = AppStorage(wrappedValue: false, AISettings.consentKey(for: provider))
    }

    var body: some View {
        Toggle("Allow sending to \(provider.title)", isOn: $allowed)
    }
}

private struct ProviderKeySection: View {
    let provider: AIProvider
    @State private var key = ""
    @State private var savedKey: String?
    @State private var isEditing = false
    @AppStorage private var model: String

    init(provider: AIProvider) {
        self.provider = provider
        _model = AppStorage(wrappedValue: "", AISettings.modelKey(for: provider))
    }

    var body: some View {
        Section {
            if let savedKey, !isEditing {
                LabeledContent("API Key", value: masked(savedKey))
                Button("Replace Key") { isEditing = true }
                Button("Remove Key", role: .destructive) {
                    KeychainStore.delete(account: provider.rawValue)
                    self.savedKey = nil
                }
            } else {
                SecureField(provider.keyPlaceholder, text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(saveKey)
                Button("Save Key", action: saveKey)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let url = provider.keyURL {
                Link(destination: url) { Label("Get an API key", systemImage: "arrow.up.forward.square") }
            }
        } header: {
            Text("\(provider.title) API Key")
        } footer: {
            Text("Stored in the Keychain on this device only. It isn't synced or backed up, so you'll need to enter it again on a new device.")
        }
        .onAppear { savedKey = AISettings.apiKey(for: provider) }

        Section {
            Picker("Model", selection: $model) {
                ForEach(provider.suggestedModels, id: \.self) { Text($0).tag($0) }
                if !model.isEmpty && !provider.suggestedModels.contains(model) { Text(model).tag(model) }
            }
            TextField("Custom model ID", text: $model)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.callout.monospaced())
        } header: {
            Text("Model")
        } footer: {
            Text("Leave as the default unless you want a different model. Default: \(provider.defaultModel)")
        }
        .onAppear { if model.isEmpty { model = provider.defaultModel } }

        if let url = provider.privacyURL {
            Section { Link(destination: url) { Label("\(provider.title) privacy policy", systemImage: "hand.raised") } }
        }
    }

    private func saveKey() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        KeychainStore.save(trimmed, account: provider.rawValue)
        savedKey = trimmed
        key = ""
        isEditing = false
    }

    private func masked(_ key: String) -> String {
        key.count > 8 ? "\(key.prefix(6))••••\(key.suffix(4))" : "••••••••"
    }
}
