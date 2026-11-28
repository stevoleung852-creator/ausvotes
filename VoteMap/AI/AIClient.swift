import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct ChatMessage: Identifiable, Equatable {
    enum Role: String { case user, assistant }
    let id = UUID()
    var role: Role
    var text: String
    /// Hidden from the chat (e.g. the opening "explain each side" request), but still sent to the model.
    var hidden = false
}

enum AIError: LocalizedError {
    case missingKey(AIProvider)
    case http(Int, String)
    case refusal
    case truncated
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .missingKey(let p): "Add your \(p.title) API key in AI settings."
        case .http(let status, let message):
            switch status {
            case _ where message.contains("anthropic-workspace-id") || message.contains("not scoped to a workspace"):
                "This Claude API key isn't part of a workspace. In console.anthropic.com, create a key inside a workspace and paste it in AI settings."
            case _ where message.localizedCaseInsensitiveContains("credit balance"):
                "Your Claude API account is out of credit. Add credit at console.anthropic.com under Billing (a Claude Pro subscription doesn't cover the API)."
            case 401: "The API key was rejected. Check it in AI settings. (\(message))"
            case 429: "Rate limited or out of credit: \(message)"
            default: "The AI service returned an error (\(status)): \(message)"
            }
        case .refusal: "The model declined to answer this request."
        case .truncated: "The answer hit the length limit before it finished."
        case .unavailable(let reason): reason
        }
    }
}

/// One conversation with the chosen provider. Text only, streamed as it's written.
@MainActor
final class AIClient {
    func send(history: [ChatMessage], system: String, provider: AIProvider) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    switch provider {
                    case .anthropic: try await Self.runAnthropic(history, system: system, continuation)
                    case .openAI: try await Self.runOpenAI(history, system: system, continuation)
                    case .appleIntelligence: try await OnDeviceAI.run(history, system: system, continuation)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Claude — Messages API

    private static let fallbackModels: Set<String> = ["claude-fable-5-1", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5"]

    private static func runAnthropic(_ history: [ChatMessage], system: String,
                                     _ out: AsyncThrowingStream<String, Error>.Continuation) async throws {
        guard let key = AISettings.apiKey(for: .anthropic) else { throw AIError.missingKey(.anthropic) }
        let model = AISettings.model(for: .anthropic)
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        var body: [String: Any] = [
            "model": model, "max_tokens": 8000, "stream": true, "system": system,
            "messages": history.map { ["role": $0.role.rawValue, "content": $0.text] },
        ]
        if fallbackModels.contains(model) {
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        try await checkStatus(response, bytes: bytes)
        var stop: String?
        for try await line in bytes.lines {
            guard let event = eventJSON(line) else { continue }
            switch event["type"] as? String {
            case "content_block_delta":
                if let d = event["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String {
                    out.yield(t)
                }
            case "message_delta":
                stop = (event["delta"] as? [String: Any])?["stop_reason"] as? String ?? stop
            case "error":
                throw AIError.http(0, ((event["error"] as? [String: Any])?["message"] as? String) ?? "Unknown streaming error")
            default: break
            }
        }
        if stop == "refusal" { throw AIError.refusal }
        if stop == "max_tokens" { throw AIError.truncated }
    }

    // MARK: ChatGPT — Chat Completions API

    private static func runOpenAI(_ history: [ChatMessage], system: String,
                                  _ out: AsyncThrowingStream<String, Error>.Continuation) async throws {
        guard let key = AISettings.apiKey(for: .openAI) else { throw AIError.missingKey(.openAI) }
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        let body: [String: Any] = [
            "model": AISettings.model(for: .openAI), "stream": true,
            "messages": [["role": "system", "content": system]] + history.map { ["role": $0.role.rawValue, "content": $0.text] },
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        try await checkStatus(response, bytes: bytes)
        var finish: String?
        for try await line in bytes.lines {
            guard let json = eventJSON(line), let choice = (json["choices"] as? [[String: Any]])?.first else { continue }
            if let r = choice["finish_reason"] as? String { finish = r }
            let delta = choice["delta"] as? [String: Any]
            if let t = delta?["content"] as? String { out.yield(t) }
            if let t = delta?["refusal"] as? String { out.yield(t) }
        }
        if finish == "length" { throw AIError.truncated }
    }

    // MARK: Helpers

    nonisolated static func eventJSON(_ line: String) -> [String: Any]? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]", let data = payload.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    nonisolated static func checkStatus(_ response: URLResponse, bytes: URLSession.AsyncBytes) async throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        var data = Data()
        for try await byte in bytes { data.append(byte) }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let message = (json?["error"] as? [String: Any])?["message"] as? String
            ?? String(data: data, encoding: .utf8)
            ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
        throw AIError.http(http.statusCode, message)
    }
}

// MARK: - Apple Intelligence (on-device, iOS 26+)

enum OnDeviceAI {
    /// Why Apple Intelligence can't answer right now, or nil when it's ready.
    @MainActor static var problem: String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible):
                return "This device doesn't support Apple Intelligence. Choose Claude or ChatGPT and add your own API key."
            case .unavailable(.appleIntelligenceNotEnabled):
                return "Turn on Apple Intelligence in the Settings app, or choose Claude or ChatGPT."
            case .unavailable(.modelNotReady):
                return "Apple Intelligence is still downloading on this device. Keep it on Wi-Fi and charging, and try again later."
            case .unavailable:
                return "Apple Intelligence isn't available right now."
            }
        }
        #endif
        return "Apple Intelligence needs iOS 26 or later. Choose Claude or ChatGPT instead."
    }

    @MainActor static var isSupported: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available, .unavailable(.modelNotReady), .unavailable(.appleIntelligenceNotEnabled): return true
            default: return false
            }
        }
        #endif
        return false
    }

    /// The small on-device model reads a fresh session each time: instructions plus a short recap.
    @MainActor static func run(_ history: [ChatMessage], system: String,
                               _ out: AsyncThrowingStream<String, Error>.Continuation) async throws {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if let problem { throw AIError.unavailable(problem) }
            guard let last = history.last else { return }
            let recap = history.dropLast().suffix(4).map {
                "\($0.role == .user ? "Person" : "You"): \($0.text.prefix($0.role == .user ? 300 : 700))"
            }.joined(separator: "\n")
            let instructions = String(system.prefix(9000)) + (recap.isEmpty ? "" : "\n\nEARLIER IN THIS CHAT\n" + recap)
            var emitted = ""
            do {
                let session = LanguageModelSession(instructions: instructions)
                for try await snapshot in session.streamResponse(to: last.text) {
                    let text = snapshot.content
                    if text.hasPrefix(emitted) { out.yield(String(text.dropFirst(emitted.count))) }
                    emitted = text
                }
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .exceededContextWindowSize:
                    throw AIError.unavailable("This policy has more detail than Apple Intelligence can read at once. Try Claude or ChatGPT for the full picture.")
                case .guardrailViolation:
                    throw AIError.unavailable("Apple Intelligence's safety filter declined this request. Try rephrasing it.")
                default:
                    throw error
                }
            }
            return
        }
        #endif
        throw AIError.unavailable(problem ?? "Apple Intelligence isn't available.")
    }
}
