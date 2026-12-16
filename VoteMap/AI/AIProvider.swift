import Foundation
import Security

/// Which AI answers questions: Apple Intelligence on the device, or Claude / ChatGPT with the person's own API key.
/// (Same approach as Family Hug.) Requests go straight from the device to the provider — no AusVotes server.
enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case appleIntelligence, anthropic, openAI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .anthropic: "Claude"
        case .openAI: "ChatGPT"
        }
    }

    var subtitle: String {
        switch self {
        case .appleIntelligence: "On-device · free · nothing leaves this device"
        case .anthropic: "Anthropic API · uses your own API key"
        case .openAI: "OpenAI API · uses your own API key"
        }
    }

    var symbol: String {
        switch self {
        case .appleIntelligence: "apple.intelligence"
        case .anthropic: "asterisk"
        case .openAI: "bubble.left.and.text.bubble.right"
        }
    }

    var needsAPIKey: Bool { self != .appleIntelligence }

    /// The company that runs the service, named in the consent prompt.
    var company: String {
        switch self {
        case .appleIntelligence: "Apple"
        case .anthropic: "Anthropic"
        case .openAI: "OpenAI"
        }
    }

    var defaultModel: String {
        switch self {
        case .appleIntelligence: ""
        case .anthropic: "claude-opus-5-5"
        case .openAI: "gpt-5"
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .appleIntelligence: []
        case .anthropic: ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]
        case .openAI: ["gpt-5", "gpt-5-mini"]
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .appleIntelligence: ""
        case .anthropic: "sk-ant-…"
        case .openAI: "sk-…"
        }
    }

    var keyURL: URL? {
        switch self {
        case .appleIntelligence: nil
        case .anthropic: URL(string: "https://console.anthropic.com/settings/keys")
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        }
    }

    var privacyURL: URL? {
        switch self {
        case .appleIntelligence: nil
        case .anthropic: URL(string: "https://www.anthropic.com/legal/privacy")
        case .openAI: URL(string: "https://openai.com/policies/privacy-policy")
        }
    }
}

/// Assistant preferences in UserDefaults; API keys live in the Keychain.
@MainActor
enum AISettings {
    static let providerKey = "aiProvider"

    static var provider: AIProvider {
        // Default to Apple Intelligence where this device supports it, otherwise Claude.
        AIProvider(rawValue: UserDefaults.standard.string(forKey: providerKey) ?? "")
            ?? (OnDeviceAI.isSupported ? .appleIntelligence : .anthropic)
    }

    static func modelKey(for provider: AIProvider) -> String { "aiModel.\(provider.rawValue)" }

    static func model(for provider: AIProvider) -> String {
        let stored = UserDefaults.standard.string(forKey: modelKey(for: provider)) ?? ""
        return stored.isEmpty ? provider.defaultModel : stored
    }

    static func apiKey(for provider: AIProvider) -> String? {
        guard let key = KeychainStore.read(account: provider.rawValue), !key.isEmpty else { return nil }
        return key
    }

    /// Whether the person has allowed questions to be sent to this provider. Apple Intelligence runs on the
    /// device, so it needs no permission; Claude and ChatGPT ask once, before anything is sent.
    static func consentKey(for provider: AIProvider) -> String { "aiConsent.\(provider.rawValue)" }

    static func hasConsent(_ provider: AIProvider) -> Bool {
        !provider.needsAPIKey || UserDefaults.standard.bool(forKey: consentKey(for: provider))
    }

    /// Ready to answer: Apple Intelligence available, or a key saved for Claude / ChatGPT.
    static func isReady(_ provider: AIProvider) -> Bool {
        provider == .appleIntelligence ? OnDeviceAI.problem == nil : apiKey(for: provider) != nil
    }
}

/// API keys in the iOS Keychain: this device only, while unlocked, never synced to iCloud.
enum KeychainStore {
    private static let service = "AusVotes.AIKeys"

    static func save(_ value: String, account: String) {
        delete(account: account)
        guard !value.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: Data(value.utf8),
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
