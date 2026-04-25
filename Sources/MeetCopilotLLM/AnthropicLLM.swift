import Foundation
import MeetCopilotCore

/// LLM provider that speaks Anthropic's `/v1/messages` wire format.
///
/// Differences from `OpenAICompatibleLLM`:
///   * `system` is a top-level field, not a message role.
///   * Streaming SSE event types are Anthropic-specific
///     (`content_block_delta` carries the text increments).
///   * Authentication is `x-api-key` plus `anthropic-version`.
///
/// Prompt caching: the system prompt is sent as an array of content
/// blocks with `cache_control: {"type":"ephemeral"}` so Anthropic can
/// reuse it across requests. For prompts under the per-model cache
/// minimum (1024 tokens for Sonnet/Opus, 4096 for Haiku) the marker is
/// silently ignored, so it is harmless to include unconditionally.
public struct AnthropicLLM: LLMProvider {
    public let endpoint: ProviderEndpoint
    public let apiKey: APIKey
    public let anthropicVersion: String
    private let session: URLSession
    private let logger: AppLogger

    public init(
        endpoint: ProviderEndpoint,
        apiKey: APIKey,
        anthropicVersion: String = "2023-06-01",
        session: URLSession = .shared,
        logger: AppLogger = AppLogger(subsystem: "app.meetcopilot", category: "llm.anthropic")
    ) {
        self.endpoint = endpoint
        self.apiKey = apiKey
        self.anthropicVersion = anthropicVersion
        self.session = session
        self.logger = logger
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.run(request, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(
        _ request: ChatRequest,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) async throws {
        try EndpointValidation.validate(endpoint.url)
        guard !apiKey.isEmpty else { throw LLMError.missingAPIKey }

        var urlRequest = URLRequest(url: endpoint.url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue(apiKey.raw, forHTTPHeaderField: "x-api-key")
        urlRequest.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        for (k, v) in endpoint.extraHeaders {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }

        let modelName = request.model.isEmpty ? endpoint.model : request.model
        urlRequest.httpBody = try Self.encode(request: request, model: modelName)

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: urlRequest)
        } catch {
            throw LLMError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw LLMError.transport("non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = try await collectBody(bytes)
            logger.error("Anthropic HTTP \(http.statusCode)")
            throw LLMError.http(status: http.statusCode, body: body)
        }

        if request.stream {
            try await consumeSSE(bytes: bytes, continuation: continuation)
        } else {
            let body = try await collectBody(bytes)
            try Self.emitNonStreamingResult(body: body, continuation: continuation)
        }
    }

    private func consumeSSE(
        bytes: URLSession.AsyncBytes,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) async throws {
        var parser = SSEParser()
        var stopReason: String?

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let events = parser.feed(line + "\n")
            for event in events {
                switch event {
                case .done:
                    continuation.yield(.finished(reason: stopReason))
                    return
                case .data(let json):
                    if let reason = try Self.handleStreamPayload(json, into: continuation) {
                        stopReason = reason
                    }
                }
            }
        }
        continuation.yield(.finished(reason: stopReason))
    }

    // MARK: - Encoding

    private static func encode(request: ChatRequest, model: String) throws -> Data {
        var systemBlocks: [[String: Any]] = []
        var conversation: [[String: Any]] = []
        for msg in request.messages {
            switch msg.role {
            case .system:
                systemBlocks.append([
                    "type": "text",
                    "text": msg.content,
                    "cache_control": ["type": "ephemeral"],
                ])
            case .user:
                conversation.append(["role": "user", "content": msg.content])
            case .assistant:
                conversation.append(["role": "assistant", "content": msg.content])
            }
        }

        var body: [String: Any] = [
            "model": model,
            "messages": conversation,
            "stream": request.stream,
            // Anthropic requires max_tokens; use a generous default if
            // the caller did not specify one.
            "max_tokens": request.maxTokens ?? 1024,
        ]
        if !systemBlocks.isEmpty {
            body["system"] = systemBlocks
        }
        if let v = request.temperature { body["temperature"] = v }
        if !request.stop.isEmpty { body["stop_sequences"] = request.stop }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    // MARK: - Decoding

    private struct StreamEvent: Decodable {
        let type: String
        let delta: Delta?
        let content_block: ContentBlock?
        struct Delta: Decodable {
            let type: String?
            let text: String?
            let stop_reason: String?
        }
        struct ContentBlock: Decodable {
            let type: String?
            let text: String?
        }
    }

    private struct NonStreamingResponse: Decodable {
        let content: [ContentBlock]
        let stop_reason: String?
        struct ContentBlock: Decodable {
            let type: String
            let text: String?
        }
    }

    private static func handleStreamPayload(
        _ json: String,
        into continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) throws -> String? {
        guard let data = json.data(using: .utf8) else {
            throw LLMError.decoding("non-utf8 SSE payload")
        }
        let decoded: StreamEvent
        do {
            decoded = try JSONDecoder().decode(StreamEvent.self, from: data)
        } catch {
            throw LLMError.decoding("\(error)")
        }
        switch decoded.type {
        case "content_block_delta":
            if let text = decoded.delta?.text, !text.isEmpty {
                continuation.yield(.delta(text))
            }
        case "content_block_start":
            // Some Anthropic-compatible gateways embed initial text here.
            if let text = decoded.content_block?.text, !text.isEmpty {
                continuation.yield(.delta(text))
            }
        case "message_delta":
            if let reason = decoded.delta?.stop_reason {
                return reason
            }
        case "message_stop":
            return nil
        default:
            break
        }
        return nil
    }

    private static func emitNonStreamingResult(
        body: String,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) throws {
        guard let data = body.data(using: .utf8) else {
            throw LLMError.decoding("non-utf8 response")
        }
        let decoded: NonStreamingResponse
        do {
            decoded = try JSONDecoder().decode(NonStreamingResponse.self, from: data)
        } catch {
            throw LLMError.decoding("\(error)")
        }
        for block in decoded.content where block.type == "text" {
            if let text = block.text, !text.isEmpty {
                continuation.yield(.delta(text))
            }
        }
        continuation.yield(.finished(reason: decoded.stop_reason))
    }

    private func collectBody(_ bytes: URLSession.AsyncBytes) async throws -> String {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
