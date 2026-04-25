import Foundation

/// Parses an HTTP Server-Sent Events stream into discrete `data:` payloads.
/// Handles multi-line `data:` fields concatenated by newline per the spec,
/// and emits `nil` when the upstream signals `[DONE]`.
struct SSEParser {
    private var buffer = ""

    /// Feed a chunk of text. Returns the JSON payloads (still as strings)
    /// that became complete with this chunk.
    mutating func feed(_ chunk: String) -> [SSEEvent] {
        buffer += chunk
        var events: [SSEEvent] = []

        while let range = buffer.range(of: "\n\n") {
            let block = String(buffer[..<range.lowerBound])
            buffer.removeSubrange(..<range.upperBound)
            if let event = Self.parseBlock(block) {
                events.append(event)
            }
        }
        return events
    }

    private static func parseBlock(_ block: String) -> SSEEvent? {
        var dataLines: [String] = []
        for rawLine in block.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix(":") { continue }     // comment
            guard let colon = line.firstIndex(of: ":") else { continue }
            let field = String(line[..<colon])
            var value = String(line[line.index(after: colon)...])
            if value.first == " " { value.removeFirst() }
            if field == "data" {
                dataLines.append(value)
            }
        }
        guard !dataLines.isEmpty else { return nil }
        let data = dataLines.joined(separator: "\n")
        if data == "[DONE]" {
            return .done
        }
        return .data(data)
    }
}

enum SSEEvent {
    case data(String)
    case done
}
