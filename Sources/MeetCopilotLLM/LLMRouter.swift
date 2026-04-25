import Foundation

/// Per-task routing of LLM calls. Translation, summarization, and
/// suggestion may all use different models — typically a small/fast model
/// for translation and a larger one for suggestions.
public enum LLMTask: String, Sendable, CaseIterable {
    case translation
    case summary
    case suggestion
}

public actor LLMRouter {
    private var providers: [LLMTask: [LLMProvider]]

    /// `providers[.task]` is an ordered list: index 0 is the primary,
    /// later entries are fallbacks tried in order on failure.
    public init(providers: [LLMTask: [LLMProvider]]) {
        self.providers = providers
    }

    public func setProviders(_ list: [LLMProvider], for task: LLMTask) {
        providers[task] = list
    }

    /// Stream from the primary provider. If it throws before yielding any
    /// chunk, fall through to the next provider in the list. Once any
    /// chunk has been yielded, stick with that provider — partial output
    /// is more useful than re-doing the request silently.
    public func stream(
        _ request: ChatRequest,
        for task: LLMTask
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let chain = providers[task] ?? []
        return AsyncThrowingStream { continuation in
            let runner = Task {
                guard !chain.isEmpty else {
                    continuation.finish(throwing: LLMError.invalidEndpoint)
                    return
                }
                var lastError: Error?
                for provider in chain {
                    var produced = false
                    do {
                        for try await event in provider.stream(request) {
                            produced = true
                            continuation.yield(event)
                        }
                        continuation.finish()
                        return
                    } catch {
                        lastError = error
                        if produced {
                            continuation.finish(throwing: error)
                            return
                        }
                        // No output yet; try the next provider.
                    }
                }
                continuation.finish(throwing: lastError ?? LLMError.transport("no providers"))
            }
            continuation.onTermination = { _ in runner.cancel() }
        }
    }
}
