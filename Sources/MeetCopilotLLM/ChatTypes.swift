import Foundation

public enum ChatRole: String, Sendable, Codable {
    case system
    case user
    case assistant
}

public struct ChatMessage: Sendable, Codable, Hashable {
    public let role: ChatRole
    public let content: String

    public init(role: ChatRole, content: String) {
        self.role = role
        self.content = content
    }

    public static func system(_ content: String) -> ChatMessage {
        ChatMessage(role: .system, content: content)
    }
    public static func user(_ content: String) -> ChatMessage {
        ChatMessage(role: .user, content: content)
    }
    public static func assistant(_ content: String) -> ChatMessage {
        ChatMessage(role: .assistant, content: content)
    }
}

public struct ChatRequest: Sendable {
    public var model: String
    public var messages: [ChatMessage]
    public var maxTokens: Int?
    public var temperature: Double?
    public var stop: [String]
    public var stream: Bool

    public init(
        model: String,
        messages: [ChatMessage],
        maxTokens: Int? = nil,
        temperature: Double? = nil,
        stop: [String] = [],
        stream: Bool = true
    ) {
        self.model = model
        self.messages = messages
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.stop = stop
        self.stream = stream
    }
}

public enum ChatStreamEvent: Sendable {
    /// A new chunk of assistant text. May be a single token or many.
    case delta(String)
    /// The stream finished cleanly.
    case finished(reason: String?)
}

public enum LLMError: LocalizedError, Sendable {
    case invalidEndpoint
    case missingAPIKey
    case http(status: Int, body: String)
    case decoding(String)
    case transport(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "endpoint URL invalid or no provider configured"
        case .missingAPIKey:
            return "LLM API key is empty"
        case .http(let status, let body):
            let snippet = body.prefix(300)
            return "HTTP \(status): \(snippet)"
        case .decoding(let detail):
            return "response decode failed: \(detail)"
        case .transport(let detail):
            return "transport error: \(detail)"
        case .cancelled:
            return "cancelled"
        }
    }
}
