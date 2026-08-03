import Foundation
import AppKit

// MARK: - Wire formats

/// The request/response shape an endpoint speaks. Any endpoint that matches one
/// of these can be used, regardless of who runs it.
enum AIWireFormat: String, Codable, CaseIterable, Identifiable {
    /// Anthropic Messages API — `POST {base}/messages`, `x-api-key` header.
    case anthropic
    /// OpenAI Chat Completions — `POST {base}/chat/completions`, bearer token.
    /// This is the de facto standard: OpenRouter, Ollama, LM Studio, Together,
    /// Groq, vLLM and most self-hosted gateways all speak it.
    case openai
    /// Replicate predictions — `POST {base}/predictions` then poll until done.
    case replicate

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .anthropic: return "Anthropic Messages"
        case .openai: return "OpenAI Chat Completions"
        case .replicate: return "Replicate Predictions"
        }
    }
}

// MARK: - Providers

/// A known endpoint the user can pick from the dropdown, plus the `.custom`
/// escape hatch for anything else that speaks a supported format.
struct AIProvider: Identifiable, Hashable {
    let id: String
    let name: String
    let format: AIWireFormat
    let baseURL: String
    let defaultModel: String
    /// Where the user goes to get a key. `nil` for endpoints that need none.
    let keyURL: String?
    let requiresKey: Bool

    static let customID = "custom"

    static let all: [AIProvider] = [
        AIProvider(
            id: "anthropic",
            name: "Claude (Anthropic)",
            format: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            defaultModel: "claude-opus-5",
            keyURL: "https://console.anthropic.com/settings/keys",
            requiresKey: true
        ),
        AIProvider(
            id: "openai",
            name: "OpenAI",
            format: .openai,
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4o",
            keyURL: "https://platform.openai.com/api-keys",
            requiresKey: true
        ),
        AIProvider(
            id: "replicate",
            name: "Replicate",
            format: .replicate,
            baseURL: "https://api.replicate.com/v1",
            defaultModel: "anthropic/claude-4-sonnet",
            keyURL: "https://replicate.com/account/api-tokens",
            requiresKey: true
        ),
        AIProvider(
            id: "openrouter",
            name: "OpenRouter",
            format: .openai,
            baseURL: "https://openrouter.ai/api/v1",
            defaultModel: "anthropic/claude-opus-4.5",
            keyURL: "https://openrouter.ai/keys",
            requiresKey: true
        ),
        AIProvider(
            id: "ollama",
            name: "Ollama (local)",
            format: .openai,
            baseURL: "http://localhost:11434/v1",
            defaultModel: "llama3.2",
            keyURL: nil,
            requiresKey: false
        ),
        AIProvider(
            id: AIProvider.customID,
            name: "Enter your own URL…",
            format: .openai,
            baseURL: "",
            defaultModel: "",
            keyURL: nil,
            requiresKey: false
        )
    ]

    static func provider(id: String) -> AIProvider {
        all.first { $0.id == id } ?? all[0]
    }

    var isCustom: Bool { id == AIProvider.customID }
}

// MARK: - Image attachments

/// An image the user attached to a message.
///
/// The bytes are held in memory only. They are deliberately *not* written to
/// the persisted transcript: UserDefaults is the wrong place for multi-megabyte
/// blobs, and a handful of screenshots would bloat it badly.
struct ChatAttachment: Identifiable, Equatable {
    let id = UUID()
    let base64: String
    let mediaType: String
    let pixelSize: CGSize

    static func == (lhs: ChatAttachment, rhs: ChatAttachment) -> Bool { lhs.id == rhs.id }
}

enum ChatImage {
    /// Long-edge cap before upload. Larger images cost proportionally more
    /// tokens without helping the model much at chat resolutions.
    static let maxDimension: CGFloat = 1568

    /// Downscales and JPEG-encodes an image for upload.
    static func attachment(from image: NSImage) -> ChatAttachment? {
        guard let source = cgImage(from: image) else { return nil }

        let width = CGFloat(source.width)
        let height = CGFloat(source.height)
        let scale = min(1, maxDimension / max(width, height))
        let target = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())

        guard let context = CGContext(
            data: nil,
            width: Int(target.width),
            height: Int(target.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        context.interpolationQuality = .high
        context.draw(source, in: CGRect(origin: .zero, size: target))
        guard let scaled = context.makeImage() else { return nil }

        // JPEG rather than PNG: a full-screen PNG screenshot base64s to several
        // megabytes, which is wasteful over the wire for no visible gain here.
        let rep = NSBitmapImageRep(cgImage: scaled)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        else { return nil }

        return ChatAttachment(
            base64: data.base64EncodedString(),
            mediaType: "image/jpeg",
            pixelSize: target
        )
    }

    static func attachment(fromPasteboard pasteboard: NSPasteboard) -> ChatAttachment? {
        // File promises and copied files arrive as URLs; screenshots arrive as
        // raw image data.
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
           let url = urls.first, let image = NSImage(contentsOf: url) {
            return attachment(from: image)
        }
        if let image = NSImage(pasteboard: pasteboard) {
            return attachment(from: image)
        }
        return nil
    }

    private static func cgImage(from image: NSImage) -> CGImage? {
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    static func nsImage(from attachment: ChatAttachment) -> NSImage? {
        guard let data = Data(base64Encoded: attachment.base64) else { return nil }
        return NSImage(data: data)
    }
}

// MARK: - Settings

/// Everything the chat needs to reach an endpoint. Keys and model names are
/// stored per provider so switching back and forth doesn't lose configuration.
struct AISettings {
    private enum Key {
        static let providerID = "ai.providerID"
        static let customBaseURL = "ai.custom.baseURL"
        static let customFormat = "ai.custom.format"
        static func apiKey(_ id: String) -> String { "ai.key.\(id)" }
        static func model(_ id: String) -> String { "ai.model.\(id)" }
        /// Key written by the pre-dropdown Replicate-only build.
        static let legacyReplicateKey = "replicateAPIKey"
    }

    private static var defaults: UserDefaults { .standard }

    static var providerID: String {
        get { defaults.string(forKey: Key.providerID) ?? AIProvider.all[0].id }
        set { defaults.set(newValue, forKey: Key.providerID) }
    }

    static var provider: AIProvider { AIProvider.provider(id: providerID) }

    static var customBaseURL: String {
        get { defaults.string(forKey: Key.customBaseURL) ?? "" }
        set { defaults.set(newValue, forKey: Key.customBaseURL) }
    }

    /// Anthropic-only: output_config.effort. Values per the Messages API.
    static let effortLevels = ["low", "medium", "high", "xhigh", "max"]

    static var effort: String {
        get {
            let stored = defaults.string(forKey: "ai.anthropic.effort") ?? "high"
            return effortLevels.contains(stored) ? stored : "high"
        }
        set { defaults.set(newValue, forKey: "ai.anthropic.effort") }
    }

    /// Anthropic-only: adaptive thinking on/off.
    static var thinkingEnabled: Bool {
        get { defaults.object(forKey: "ai.anthropic.thinking") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "ai.anthropic.thinking") }
    }

    static var customFormat: AIWireFormat {
        get {
            guard let raw = defaults.string(forKey: Key.customFormat),
                  let format = AIWireFormat(rawValue: raw) else { return .openai }
            return format
        }
        set { defaults.set(newValue.rawValue, forKey: Key.customFormat) }
    }

    static func apiKey(for provider: AIProvider) -> String {
        defaults.string(forKey: Key.apiKey(provider.id)) ?? ""
    }

    static func setAPIKey(_ key: String, for provider: AIProvider) {
        defaults.set(key, forKey: Key.apiKey(provider.id))
    }

    static func model(for provider: AIProvider) -> String {
        let stored = defaults.string(forKey: Key.model(provider.id)) ?? ""
        return stored.isEmpty ? provider.defaultModel : stored
    }

    static func setModel(_ model: String, for provider: AIProvider) {
        defaults.set(model, forKey: Key.model(provider.id))
    }

    /// Resolved endpoint values for the current selection.
    static var activeFormat: AIWireFormat {
        provider.isCustom ? customFormat : provider.format
    }

    static var activeBaseURL: String {
        let raw = provider.isCustom ? customBaseURL : provider.baseURL
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static var activeModel: String { model(for: provider) }

    static var activeAPIKey: String { apiKey(for: provider) }

    /// True once the current provider has everything it needs to send a message.
    static var isConfigured: Bool {
        guard !activeBaseURL.isEmpty, !activeModel.isEmpty else { return false }
        if provider.requiresKey || provider.isCustom {
            // Custom endpoints may legitimately be unauthenticated, so only
            // named providers that declare a key requirement are gated on it.
            if provider.requiresKey && activeAPIKey.isEmpty { return false }
        }
        return true
    }

    /// Moves the key written by the old Replicate-only build into the
    /// per-provider store, once, so existing users aren't asked to re-enter it.
    static func migrateLegacyReplicateKeyIfNeeded() {
        guard let legacy = defaults.string(forKey: Key.legacyReplicateKey),
              !legacy.isEmpty else { return }
        let replicate = AIProvider.provider(id: "replicate")
        if apiKey(for: replicate).isEmpty {
            setAPIKey(legacy, for: replicate)
            if defaults.string(forKey: Key.providerID) == nil {
                providerID = replicate.id
            }
        }
        defaults.removeObject(forKey: Key.legacyReplicateKey)
    }
}

// MARK: - Service

@MainActor
class AIChatService: ObservableObject {
    static let shared = AIChatService()

    /// The full transcript. This is the single source of truth — the view
    /// renders it directly rather than keeping a parallel copy.
    @Published private(set) var messages: [ChatMessage] = []
    @Published var isLoading = false
    @Published var lastError: String?
    /// Token counts from the most recent reply, surfaced by `/usage`.
    @Published private(set) var lastUsage: TokenUsage?
    /// Rate-limit state from the last response's headers.
    @Published private(set) var lastRateLimits: RateLimitSnapshot?
    /// Images staged for the next message. Vision is Anthropic-only here.
    @Published private(set) var pendingAttachments: [ChatAttachment] = []

    /// Whether the active endpoint can accept images at all.
    var supportsImages: Bool { AISettings.activeFormat == .anthropic }

    @discardableResult
    func attach(_ attachment: ChatAttachment) -> Bool {
        guard supportsImages else { return false }
        pendingAttachments.append(attachment)
        return true
    }

    func removeAttachment(_ attachment: ChatAttachment) {
        pendingAttachments.removeAll { $0.id == attachment.id }
    }

    func clearAttachments() { pendingAttachments.removeAll() }

    /// Bumped whenever settings change so views re-read `AISettings`.
    @Published private(set) var configurationRevision = 0

    private let session = URLSession.shared
    private let maxHistoryCount = 20
    // Anthropic counts thinking against max_tokens alongside the reply, and
    // adaptive thinking is on by default, so 1024 truncated answers mid-sentence.
    static let maxOutputTokens = 4096
    private var maxTokens: Int { Self.maxOutputTokens }
    /// The client renders markdown, so the model is told what it can safely use
    /// and — just as importantly — what will look bad in a narrow panel.
    private let systemPrompt = """
        You are a concise assistant embedded in a macOS notch. The panel is narrow, \
        so keep answers short and skip preamble.

        Your responses are rendered as markdown. You may use:
        - **bold**, *italic*, `inline code`, ~~strikethrough~~, and [links](https://example.com)
        - fenced code blocks with a language tag
        - bulleted and numbered lists
        - tables, block quotes, and `---` rules
        - headings, but sparingly — the panel is small

        Keep tables to 3 columns or fewer with short cell values; wide tables are \
        hard to read here. Prefer a list over a table when there are only two \
        columns. Do not nest lists more than one level deep.
        """

    private init() {
        AISettings.migrateLegacyReplicateKeyIfNeeded()
        loadMessages()
    }

    // MARK: Configuration

    func configurationDidChange() {
        configurationRevision += 1
    }

    // MARK: Persistence

    private static let messagesKey = "ai.chatMessages"

    private func loadMessages() {
        guard let data = UserDefaults.standard.data(forKey: Self.messagesKey),
              let decoded = try? JSONDecoder().decode([ChatMessage].self, from: data) else { return }
        messages = decoded
    }

    private func saveMessages() {
        guard let encoded = try? JSONEncoder().encode(messages) else { return }
        UserDefaults.standard.set(encoded, forKey: Self.messagesKey)
    }

    func clearConversation() {
        messages.removeAll()
        lastError = nil
        saveMessages()
    }

    // MARK: Sending

    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // An image on its own is a valid message; the model is asked to
        // describe it.
        guard !trimmed.isEmpty || !pendingAttachments.isEmpty else { return }

        if trimmed.hasPrefix("/") {
            runCommand(trimmed)
            return
        }

        let outgoing = supportsImages ? pendingAttachments : []
        messages.append(ChatMessage(text: trimmed, kind: .user, attachments: outgoing))
        pendingAttachments.removeAll()
        trimHistory()
        saveMessages()

        isLoading = true
        lastError = nil
        defer { isLoading = false }

        do {
            let reply = try await requestCompletion(for: trimmed, attachments: outgoing)
            messages.append(ChatMessage(text: reply, isFromUser: false))
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastError = message
            messages.append(ChatMessage(text: message, isFromUser: false, isError: true))
        }
        trimHistory()
        saveMessages()
    }

    // MARK: Slash commands

    private func note(_ text: String) {
        messages.append(ChatMessage(text: text, kind: .note))
        trimHistory()
        saveMessages()
    }

    private func runCommand(_ input: String) {
        let parts = input.dropFirst().split(separator: " ", maxSplits: 1).map(String.init)
        let name = parts.first?.lowercased() ?? ""
        let argument = parts.count > 1
            ? parts[1].trimmingCharacters(in: .whitespaces)
            : ""

        guard let command = ChatCommand.named(name) else {
            note("Unknown command `/\(name)`. Try `/help`.")
            return
        }

        // Effort, thinking and usage are Anthropic Messages API concepts. On any
        // other endpoint they'd either be rejected or silently ignored, so
        // they're refused up front instead.
        if command.anthropicOnly && AISettings.activeFormat != .anthropic {
            note("`/\(command.name)` only works with the Anthropic API. Current provider **\(AISettings.provider.name)** speaks \(AISettings.activeFormat.displayName).")
            return
        }

        switch command.name {
        case "help":
            let anthropic = AISettings.activeFormat == .anthropic
            var lines = ["| Command | Description |", "| --- | --- |"]
            for entry in ChatCommand.all {
                let available = !entry.anthropicOnly || anthropic
                let mark = available ? "" : " *(Anthropic only)*"
                // Argument hints contain pipes (`[on|off]`), which would
                // otherwise be read as extra column separators.
                let usage = ChatMarkdown.escapingTableCell(entry.usage)
                lines.append("| `\(usage)` | \(entry.summary)\(mark) |")
            }
            note(lines.joined(separator: "\n"))

        case "clear":
            clearConversation()

        case "model":
            if argument.isEmpty {
                var text = "Model is **\(AISettings.activeModel)** on \(AISettings.provider.name)."
                if AISettings.activeFormat == .anthropic {
                    text += "\n\nShortcuts: \(ClaudeModelAlias.aliasList). Type a full ID to pin a version."
                }
                note(text)
            } else {
                let resolved = ClaudeModelAlias.resolve(argument, format: AISettings.activeFormat)
                AISettings.setModel(resolved.model, for: AISettings.provider)
                configurationDidChange()
                if let matched = resolved.matched {
                    note("Model set to **\(resolved.model)** (from `\(matched)`).")
                } else {
                    note("Model set to **\(resolved.model)**.")
                }
            }

        case "provider":
            if argument.isEmpty {
                let list = AIProvider.all
                    .filter { !$0.isCustom }
                    .map { "`\($0.id)`" }
                    .joined(separator: ", ")
                note("Provider is **\(AISettings.provider.name)**.\n\nAvailable: \(list), `custom`")
            } else if AIProvider.all.contains(where: { $0.id == argument.lowercased() }) {
                AISettings.providerID = argument.lowercased()
                configurationDidChange()
                note("Switched to **\(AISettings.provider.name)** (\(AISettings.activeModel)).")
            } else {
                note("No provider `\(argument)`. Run `/provider` to list them.")
            }

        case "effort":
            if argument.isEmpty {
                note("Effort is **\(AISettings.effort)**. Options: \(AISettings.effortLevels.map { "`\($0)`" }.joined(separator: ", ")).")
            } else if AISettings.effortLevels.contains(argument.lowercased()) {
                let level = argument.lowercased()
                // Disabled thinking is only accepted at effort high or below;
                // pairing it with xhigh/max is rejected by the API.
                if !AISettings.thinkingEnabled && (level == "xhigh" || level == "max") {
                    AISettings.thinkingEnabled = true
                    AISettings.effort = level
                    note("Effort set to **\(level)**. Thinking re-enabled — it can't be off above `high`.")
                } else {
                    AISettings.effort = level
                    note("Effort set to **\(level)**.")
                }
                configurationDidChange()
            } else {
                note("Invalid effort `\(argument)`. Options: \(AISettings.effortLevels.map { "`\($0)`" }.joined(separator: ", ")).")
            }

        case "thinking":
            switch argument.lowercased() {
            case "":
                note("Thinking is **\(AISettings.thinkingEnabled ? "on" : "off")** (effort `\(AISettings.effort)`).")
            case "on", "true", "adaptive":
                AISettings.thinkingEnabled = true
                configurationDidChange()
                note("Adaptive thinking **on**.")
            case "off", "false", "disabled":
                if AISettings.effort == "xhigh" || AISettings.effort == "max" {
                    note("Can't disable thinking at effort `\(AISettings.effort)` — the API rejects it above `high`. Lower it with `/effort high` first.")
                } else {
                    AISettings.thinkingEnabled = false
                    configurationDidChange()
                    note("Adaptive thinking **off**.")
                }
            default:
                note("Use `/thinking on` or `/thinking off`.")
            }

        case "usage":
            if let usage = lastUsage {
                messages.append(ChatMessage(
                    text: usage.summary, kind: .note,
                    usage: usage, rateLimits: lastRateLimits
                ))
                trimHistory()
                saveMessages()
            } else {
                note("No usage recorded yet — send a message first.")
            }

        default:
            note("`/\(command.name)` isn't implemented yet.")
        }
    }

    private func trimHistory() {
        if messages.count > maxHistoryCount {
            messages = Array(messages.suffix(maxHistoryCount))
        }
    }

    /// Prior turns, excluding the message we're about to send. Slash-command
    /// notes and error bubbles are local UI only and never replayed as context.
    private var priorTurns: [ChatMessage] {
        Array(messages.dropLast().filter(\.isConversational).suffix(10))
    }

    private func requestCompletion(
        for newMessage: String,
        attachments: [ChatAttachment]
    ) async throws -> String {
        guard AISettings.isConfigured else { throw AIChatError.notConfigured }
        switch AISettings.activeFormat {
        case .anthropic: return try await sendAnthropic(newMessage, attachments: attachments)
        case .openai: return try await sendOpenAI(newMessage)
        case .replicate: return try await sendReplicate(newMessage)
        }
    }

    // MARK: Anthropic Messages API

    private func sendAnthropic(
        _ newMessage: String,
        attachments: [ChatAttachment] = []
    ) async throws -> String {
        var request = try makeRequest(path: "/messages")
        request.setValue(AISettings.activeAPIKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        var wireMessages: [[String: Any]] = priorTurns.map { message in
            ["role": message.isFromUser ? "user" : "assistant", "content": message.text]
        }

        if attachments.isEmpty {
            wireMessages.append(["role": "user", "content": newMessage])
        } else {
            // Images come before the text block, which is what the API expects
            // and what the model reads most reliably.
            var content: [[String: Any]] = attachments.map { attachment in
                [
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": attachment.mediaType,
                        "data": attachment.base64
                    ]
                ]
            }
            content.append([
                "type": "text",
                "text": newMessage.isEmpty ? "Describe this image." : newMessage
            ])
            wireMessages.append(["role": "user", "content": content])
        }

        var body: [String: Any] = [
            "model": AISettings.activeModel,
            "max_tokens": maxTokens,
            "system": systemPrompt,
            "messages": wireMessages,
            "output_config": ["effort": AISettings.effort]
        ]
        // Adaptive is the modern thinking mode; `budget_tokens` is rejected on
        // current models. Disabling is only legal at effort high or below, so
        // the guard here mirrors what /effort and /thinking already enforce.
        if AISettings.thinkingEnabled
            || AISettings.effort == "xhigh" || AISettings.effort == "max" {
            body["thinking"] = ["type": "adaptive"]
        } else {
            body["thinking"] = ["type": "disabled"]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let json = try await performJSON(request)
        recordUsage(from: json["usage"] as? [String: Any],
                    model: json["model"] as? String ?? AISettings.activeModel)

        if let stopReason = json["stop_reason"] as? String, stopReason == "refusal" {
            throw AIChatError.refused
        }
        // content is a list of blocks; concatenate every text block.
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.isEmpty else { throw AIChatError.invalidResponse }
        return text
    }

    // MARK: OpenAI Chat Completions (and every gateway that mirrors it)

    private func sendOpenAI(_ newMessage: String) async throws -> String {
        var request = try makeRequest(path: "/chat/completions")
        let key = AISettings.activeAPIKey
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        var wireMessages: [[String: Any]] = [["role": "system", "content": systemPrompt]]
        wireMessages += priorTurns.map { message in
            ["role": message.isFromUser ? "user" : "assistant", "content": message.text]
        }
        wireMessages.append(["role": "user", "content": newMessage])

        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": AISettings.activeModel,
            "max_tokens": maxTokens,
            "messages": wireMessages
        ])

        let json = try await performJSON(request)
        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String,
              !text.isEmpty else {
            throw AIChatError.invalidResponse
        }
        return text
    }

    // MARK: Replicate predictions (create, then poll)

    private func sendReplicate(_ newMessage: String) async throws -> String {
        let predictionID = try await createReplicatePrediction(prompt: replicatePrompt(for: newMessage))
        return try await pollReplicate(predictionID: predictionID)
    }

    /// Replicate's prompt input is a single string, so history is flattened.
    private func replicatePrompt(for newMessage: String) -> String {
        guard !priorTurns.isEmpty else { return newMessage }
        var prompt = "Previous conversation:\n"
        for message in priorTurns {
            prompt += "\(message.isFromUser ? "User" : "Assistant"): \(message.text)\n"
        }
        prompt += "\nCurrent message:\nUser: \(newMessage)\n\nRespond naturally, taking the conversation into account:"
        return prompt
    }

    private func createReplicatePrediction(prompt: String) async throws -> String {
        var request = try makeRequest(path: "/predictions")
        request.setValue("Token \(AISettings.activeAPIKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "version": AISettings.activeModel,
            "input": [
                "prompt": prompt,
                "max_tokens": maxTokens
            ]
        ])

        let json = try await performJSON(request, acceptedStatus: [200, 201])
        guard let id = json["id"] as? String else { throw AIChatError.invalidResponse }
        return id
    }

    private func pollReplicate(predictionID: String) async throws -> String {
        var request = try makeRequest(path: "/predictions/\(predictionID)")
        request.httpMethod = "GET"
        request.setValue("Token \(AISettings.activeAPIKey)", forHTTPHeaderField: "Authorization")

        for _ in 0..<60 {
            let json = try await performJSON(request)
            switch json["status"] as? String {
            case "succeeded":
                if let output = json["output"] as? [String] { return output.joined() }
                if let output = json["output"] as? String { return output }
                throw AIChatError.invalidResponse
            case "failed", "canceled":
                throw AIChatError.upstream(json["error"] as? String ?? "Prediction failed")
            case "starting", "processing":
                try await Task.sleep(nanoseconds: 1_000_000_000)
            default:
                throw AIChatError.invalidResponse
            }
        }
        throw AIChatError.timeout
    }

    private func recordUsage(from usage: [String: Any]?, model: String) {
        guard let usage else { return }
        lastUsage = TokenUsage(
            inputTokens: usage["input_tokens"] as? Int ?? 0,
            outputTokens: usage["output_tokens"] as? Int ?? 0,
            cacheReadTokens: usage["cache_read_input_tokens"] as? Int ?? 0,
            cacheCreationTokens: usage["cache_creation_input_tokens"] as? Int ?? 0,
            model: model
        )
    }

    // MARK: HTTP plumbing

    private func makeRequest(path: String) throws -> URLRequest {
        guard let url = URL(string: AISettings.activeBaseURL + path) else {
            throw AIChatError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    @discardableResult
    private func performJSON(_ request: URLRequest, acceptedStatus: Set<Int> = [200]) async throws -> [String: Any] {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AIChatError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else { throw AIChatError.invalidResponse }

        // Rate-limit headers ride on every response, including errors — a 429
        // is exactly when this is most worth capturing.
        let limits = RateLimitSnapshot(headers: http.allHeaderFields)
        if !limits.isEmpty { lastRateLimits = limits }

        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]

        guard acceptedStatus.contains(http.statusCode) else {
            throw AIChatError.http(http.statusCode, Self.errorMessage(from: json))
        }
        guard let json else { throw AIChatError.invalidResponse }
        return json
    }

    /// Both Anthropic and OpenAI nest the human-readable reason under `error`,
    /// though the inner key differs.
    private static func errorMessage(from json: [String: Any]?) -> String? {
        guard let error = json?["error"] else { return nil }
        if let dict = error as? [String: Any] {
            return dict["message"] as? String ?? dict["type"] as? String
        }
        return error as? String
    }
}

// MARK: - Errors

enum AIChatError: LocalizedError {
    case notConfigured
    case invalidURL
    case invalidResponse
    case refused
    case timeout
    case network(String)
    case http(Int, String?)
    case upstream(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Finish setting up your AI provider first."
        case .invalidURL:
            return "That base URL isn't valid."
        case .invalidResponse:
            return "The endpoint returned a response in an unexpected format."
        case .refused:
            return "The model declined to answer that request."
        case .timeout:
            return "The request timed out."
        case .network(let detail):
            return "Network error: \(detail)"
        case .http(let code, let detail):
            if let detail, !detail.isEmpty { return "HTTP \(code): \(detail)" }
            return "HTTP \(code)"
        case .upstream(let detail):
            return detail
        }
    }
}
