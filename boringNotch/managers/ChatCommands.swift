import Foundation

/// Slash commands typed into the chat input.
///
/// Some map onto Anthropic-specific request parameters (`output_config.effort`,
/// `thinking`) or Anthropic response fields (`usage`). Those are declared
/// `anthropicOnly` and refuse to run against an endpoint speaking another
/// format, rather than silently doing nothing or sending a parameter the
/// endpoint will reject.
struct ChatCommand {
    let name: String
    let argumentHint: String?
    let summary: String
    let anthropicOnly: Bool

    var usage: String { argumentHint.map { "/\(name) \($0)" } ?? "/\(name)" }

    static let all: [ChatCommand] = [
        ChatCommand(name: "help", argumentHint: nil,
                    summary: "List available commands", anthropicOnly: false),
        ChatCommand(name: "clear", argumentHint: nil,
                    summary: "Clear the conversation", anthropicOnly: false),
        ChatCommand(name: "model", argumentHint: "[name]",
                    summary: "Show or set the model", anthropicOnly: false),
        ChatCommand(name: "provider", argumentHint: "[id]",
                    summary: "Show or switch provider", anthropicOnly: false),
        ChatCommand(name: "effort", argumentHint: "[low|medium|high|xhigh|max]",
                    summary: "Show or set reasoning effort", anthropicOnly: true),
        ChatCommand(name: "thinking", argumentHint: "[on|off]",
                    summary: "Toggle adaptive thinking", anthropicOnly: true),
        ChatCommand(name: "usage", argumentHint: nil,
                    summary: "Token usage of the last reply", anthropicOnly: true),
    ]

    static func named(_ name: String) -> ChatCommand? {
        all.first { $0.name == name.lowercased() }
    }

    /// Commands whose prefix matches, for the input suggestion list.
    static func matching(_ input: String) -> [ChatCommand] {
        guard input.hasPrefix("/") else { return [] }
        let typed = input.dropFirst().split(separator: " ", maxSplits: 1)
        // Once there's a space the command is settled; stop suggesting.
        guard typed.count <= 1 else { return [] }
        let prefix = (typed.first.map(String.init) ?? "").lowercased()
        return all.filter { prefix.isEmpty || $0.name.hasPrefix(prefix) }
    }
}

/// Resolves bare family names to current model IDs, the way Claude Code does:
/// `/model sonnet` picks the latest Sonnet, while an explicit ID like
/// `claude-sonnet-4-6` is passed through untouched so you can pin a version.
enum ClaudeModelAlias {
    /// Family name -> current model ID. Update when a new generation ships.
    static let map: [(alias: String, model: String)] = [
        ("opus", "claude-opus-5"),
        ("sonnet", "claude-sonnet-5"),
        ("haiku", "claude-haiku-4-5"),
        ("fable", "claude-fable-5"),
        ("mythos", "claude-mythos-5"),
    ]

    static var aliasList: String {
        map.map { "`\($0.alias)`" }.joined(separator: ", ")
    }

    /// Returns the model to use, plus the alias that produced it (nil if the
    /// input was already an explicit ID).
    ///
    /// Aliases only apply to endpoints speaking the Anthropic format — on
    /// OpenAI or Replicate "sonnet" isn't meaningful, and on OpenRouter the ID
    /// is namespaced (`anthropic/claude-opus-4.5`), so those pass through.
    static func resolve(_ input: String, format: AIWireFormat) -> (model: String, matched: String?) {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard format == .anthropic else { return (trimmed, nil) }

        // Only a bare family name resolves. Anything carrying a version,
        // namespace or the full prefix is treated as explicit.
        let candidate = trimmed.lowercased()
        guard !candidate.contains("-"), !candidate.contains("/"), !candidate.contains(" ") else {
            return (trimmed, nil)
        }
        if let match = map.first(where: { $0.alias == candidate }) {
            return (match.model, match.alias)
        }
        return (trimmed, nil)
    }
}

/// Rate-limit state, read from the `anthropic-ratelimit-*` response headers.
///
/// This is the API's notion of "limit used" — the per-minute request and token
/// buckets for the key. It is *not* the subscription usage shown on
/// claude.ai/settings/usage: that's a claude.ai plan allowance with no public
/// API, and an API key can't see it.
struct RateLimitBucket {
    let limit: Int
    let remaining: Int
    let resetsAt: Date?

    var used: Int { max(0, limit - remaining) }
    var fraction: Double { limit > 0 ? min(1, Double(used) / Double(limit)) : 0 }
    var percent: Int { Int((fraction * 100).rounded()) }

    var resetDescription: String? {
        guard let resetsAt else { return nil }
        let seconds = Int(resetsAt.timeIntervalSinceNow.rounded())
        guard seconds > 0 else { return "now" }
        if seconds < 60 { return "\(seconds)s" }
        return "\(seconds / 60)m \(seconds % 60)s"
    }
}

struct RateLimitSnapshot {
    var requests: RateLimitBucket?
    var inputTokens: RateLimitBucket?
    var outputTokens: RateLimitBucket?

    var isEmpty: Bool { requests == nil && inputTokens == nil && outputTokens == nil }

    /// Parses the `anthropic-ratelimit-*` family. Missing headers yield nil
    /// buckets rather than zeroed ones, so the UI can omit what wasn't sent.
    init(headers: [AnyHashable: Any]) {
        func value(_ name: String) -> String? {
            if let direct = headers[name] as? String { return direct }
            // Header lookup is case-sensitive on a raw dictionary.
            return headers.first {
                ($0.key as? String)?.lowercased() == name
            }?.value as? String
        }

        func bucket(_ prefix: String) -> RateLimitBucket? {
            guard let limit = value("anthropic-ratelimit-\(prefix)-limit").flatMap(Int.init),
                  let remaining = value("anthropic-ratelimit-\(prefix)-remaining").flatMap(Int.init)
            else { return nil }
            let reset = value("anthropic-ratelimit-\(prefix)-reset")
                .flatMap { ISO8601DateFormatter().date(from: $0) }
            return RateLimitBucket(limit: limit, remaining: remaining, resetsAt: reset)
        }

        requests = bucket("requests")
        inputTokens = bucket("input-tokens")
        outputTokens = bucket("output-tokens")
    }
}

/// Token counts from the most recent reply. Anthropic and OpenAI use different
/// field names; only Anthropic's are surfaced by `/usage`.
struct TokenUsage {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var cacheReadTokens: Int = 0
    var cacheCreationTokens: Int = 0
    var model: String = ""

    var summary: String {
        var lines = [
            "**\(model)**",
            "",
            "| Metric | Tokens |",
            "| --- | --- |",
            "| Input | \(inputTokens) |",
            "| Output | \(outputTokens) |",
        ]
        if cacheReadTokens > 0 {
            lines.append("| Cache read | \(cacheReadTokens) |")
        }
        if cacheCreationTokens > 0 {
            lines.append("| Cache write | \(cacheCreationTokens) |")
        }
        lines.append("| Total | \(inputTokens + outputTokens + cacheReadTokens + cacheCreationTokens) |")
        return lines.joined(separator: "\n")
    }
}
