import Foundation
import MeetCopilotCore

/// LLM provider that speaks the OpenAI Chat Completions wire format.
///
/// Use this for: OpenAI, Azure OpenAI, OpenRouter, LiteLLM proxy,
/// Together, Groq, Anyscale, vLLM, Ollama (with `/v1/chat/completions`),
/// and any other provider that implements the same shape.
public struct OpenAICompatibleLLM: LLMProvider {
    public let endpoint: ProviderEndpoint
    public let apiKey: APIKey
    private let session: URLSession
    private let logger: AppLogger

    public init(
        endpoint: ProviderEndpoint,
        apiKey: APIKey,
        session: URLSession = .shared,
        logger: AppLogger = AppLogger(subsystem: "app.meetcopilot", category: "llm")
    ) {
        self.endpoint = endpoint
        self.apiKey = apiKey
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
        urlRequest.setValue("Bearer \(apiKey.raw)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        for (k, v) in endpoint.extraHeaders {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }

        let modelName = request.model.isEmpty ? endpoint.model : request.model
        let body = try Self.encode(request: request, model: modelName)
        urlRequest.httpBody = body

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
            logger.error("LLM HTTP \(http.statusCode)")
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
        var finishReason: String?

        for try await line in bytes.lines {
            try Task.checkCancellation()
            // bytes.lines splits on LF, but SSE blocks are separated by
            // blank lines. Re-add the newline so the parser sees the
            // original framing.
            let events = parser.feed(line + "\n")
            for event in events {
                switch event {
                case .done:
                    continuation.yield(.finished(reason: finishReason))
                    return
                case .data(let json):
                    if let reason = try Self.handleStreamPayload(json, into: continuation) {
                        finishReason = reason
                    }
                }
            }
        }
        // Stream closed without an explicit [DONE] — still emit finished.
        continuation.yield(.finished(reason: finishReason))
    }

    // MARK: - Encoding / decoding

    private static func encode(request: ChatRequest, model: String) throws -> Data {
        var body: [String: Any] = [
            "model": model,
            "messages": request.messages.map { ["role": $0.role.rawValue, "content": $0.content] },
            "stream": request.stream,
        ]
        if let v = request.maxTokens { body["max_tokens"] = v }
        if let v = request.temperature { body["temperature"] = v }
        if !request.stop.isEmpty { body["stop"] = request.stop }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
            }
            let delta: Delta?
            let finish_reason: String?
        }
        let choices: [Choice]
    }

    private struct NonStreamingResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
            let finish_reason: String?
        }
        let choices: [Choice]
    }

    private static func handleStreamPayload(
        _ json: String,
        into continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) throws -> String? {
        guard let data = json.data(using: .utf8) else {
            throw LLMError.decoding("non-utf8 SSE payload")
        }
        let chunk: StreamChunk
        do {
            chunk = try JSONDecoder().decode(StreamChunk.self, from: data)
        } catch {
            throw LLMError.decoding("\(error)")
        }
        var lastReason: String?
        for choice in chunk.choices {
            if let text = choice.delta?.content, !text.isEmpty {
                continuation.yield(.delta(text))
            }
            if let reason = choice.finish_reason {
                lastReason = reason
            }
        }
        return lastReason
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
        if let text = decoded.choices.first?.message.content {
            continuation.yield(.delta(text))
        }
        continuation.yield(.finished(reason: decoded.choices.first?.finish_reason))
    }

    private func collectBody(_ bytes: URLSession.AsyncBytes) async throws -> String {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
