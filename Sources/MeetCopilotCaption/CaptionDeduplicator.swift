import Foundation

/// Online state machine that converts a stream of "current OCR text per
/// frame" into discrete `delta` events — each carrying *only the new
/// portion* of text since the last delta was emitted.
///
/// Strategy: emit eagerly the moment new content appears. The diff is
/// computed by finding the longest suffix of the previously-emitted
/// text that is a prefix of the latest text. This handles three cases:
///   1. Caption growing word by word: emit the appended portion only.
///   2. Caption pane scrolling (oldest line falls off the top): emit
///      only the genuinely new tail.
///   3. Caption fully replaced: emit the entire new text.
///
/// Downstream the `SentenceReconstructor` is responsible for combining
/// many small deltas into well-formed sentences.
public struct CaptionDeduplicator {
    public enum Output: Equatable, Sendable {
        /// Caption text changed. `full` is the entire current caption-
        /// pane text (fed downstream into reconstruction). `diff` is the
        /// portion that wasn't in the previous emission (for display).
        case snapshot(full: String, diff: String)
        case noop
    }

    public let stableTimeout: TimeInterval
    private var lastEmittedText: String = ""

    public init(stableTimeout: TimeInterval = 0.3) {
        self.stableTimeout = stableTimeout
    }

    public mutating func feed(_ rawText: String, now: Date = Date()) -> Output {
        let text = Self.normalize(rawText)

        if text.isEmpty {
            // Brief OCR drop-out (e.g. caption faded for a frame).
            // Don't reset the anchor; if a non-empty snapshot returns
            // identical to what we had, it's still a noop.
            return .noop
        }

        if Self.looselyEqual(text, lastEmittedText) {
            return .noop
        }

        // OCR jitter: same caption rendered slightly differently between
        // frames. Suppress without moving the anchor so the next clean
        // frame still diffs cleanly against the canonical text.
        if Self.editSimilarity(text, lastEmittedText) >= 0.9 {
            return .noop
        }

        // The portion that's new since the previous emit. Used for the
        // diff-display column. Reconstruction always sees `text` (the
        // full snapshot) so it can dedupe against its sentence history.
        let diff = Self.diff(from: lastEmittedText, to: text)
        let displayed = diff.isEmpty ? text : diff
        lastEmittedText = text
        return .snapshot(full: text, diff: displayed)
    }

    public mutating func flush() -> Output {
        return .noop
    }

    // MARK: - Helpers

    /// Compute the suffix of `to` that is genuinely new compared to
    /// `from`. Tries:
    ///   1. `from` is a prefix of `to` → return what's after.
    ///   2. Some suffix of `from` (longest first) is a prefix of `to`
    ///      → return what's after that suffix.
    ///   3. No overlap found → caption was replaced; return all of `to`.
    static func diff(from: String, to: String) -> String {
        if to.isEmpty { return "" }
        if from.isEmpty { return to }
        if to.hasPrefix(from) {
            return Self.trimSpace(String(to[from.endIndex...]))
        }
        let fromArray = Array(from)
        // Longest non-trivial suffix first.
        var startIdx = 1
        while startIdx < fromArray.count {
            let suffix = String(fromArray[startIdx...])
            if !suffix.isEmpty, to.hasPrefix(suffix) {
                let off = to.index(to.startIndex, offsetBy: suffix.count)
                return Self.trimSpace(String(to[off...]))
            }
            startIdx += 1
        }
        return to
    }

    private static func trimSpace(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalize(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        var collapsed = ""
        var prevWasSpace = false
        for ch in trimmed {
            if ch.isWhitespace {
                if !prevWasSpace { collapsed.append(" ") }
                prevWasSpace = true
            } else {
                collapsed.append(ch)
                prevWasSpace = false
            }
        }
        return collapsed
    }

    /// `1 - normalizedLevenshtein(a, b)`. Returns `1.0` when the strings
    /// are identical, `0.0` when they share no characters at all.
    static func editSimilarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1.0 }
        let aArr = Array(a)
        let bArr = Array(b)
        let m = aArr.count
        let n = bArr.count
        let denom = max(m, n)
        if denom == 0 { return 1.0 }
        // Cap on input size: Levenshtein is O(mn). Normal caption text
        // is well under 500 chars; just bail to a cheap "not similar"
        // answer for anything pathological.
        if m > 600 || n > 600 { return 0.0 }
        let dist = Self.levenshtein(aArr, bArr)
        return 1.0 - Double(dist) / Double(denom)
    }

    private static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        let m = a.count
        let n = b.count
        if m == 0 { return n }
        if n == 0 { return m }
        var prev = Array(0...n)
        var cur = [Int](repeating: 0, count: n + 1)
        for i in 1...m {
            cur[0] = i
            for j in 1...n {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                cur[j] = Swift.min(
                    prev[j] + 1,
                    cur[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &cur)
        }
        return prev[n]
    }

    static func looselyEqual(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let trim: (String) -> String = { s in
            var x = s
            while let last = x.last, last.isPunctuation || last.isWhitespace {
                x.removeLast()
            }
            return x.lowercased()
        }
        return trim(a) == trim(b)
    }
}
