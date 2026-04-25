import Foundation

/// Common interface for any chat-completion-style LLM backend.
///
/// All concrete providers in this app speak the OpenAI-compatible
/// `/v1/chat/completions` wire format so that LiteLLM, OpenRouter,
/// Azure OpenAI, vLLM, Ollama, and the major SaaS APIs are all reachable
/// through a single implementation. Provider-specific knobs (Anthropic
/// prompt caching, Google safety settings, etc.) are exposed via
/// `extraHeaders` and per-provider subclasses if needed.
public protocol LLMProvider: Sendable {
    /// Stream assistant text as it is produced. Cancelling the returned
    /// task must terminate the underlying network operation.
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, Error>

    /// Convenience: run a non-streaming request and collect the full text.
    func complete(_ request: ChatRequest) async throws -> String
}

public extension LLMProvider {
    func complete(_ request: ChatRequest) async throws -> String {
        var nonStreaming = request
        nonStreaming.stream = false
        var collected = ""
        for try await event in stream(nonStreaming) {
            if case .delta(let chunk) = event {
                collected += chunk
            }
        }
        return collected
    }
}
