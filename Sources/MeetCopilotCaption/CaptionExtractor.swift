import Foundation
import Vision

/// Filters and stitches Vision text observations into a single caption
/// string. We keep the implementation deliberately simple:
///   * only the bottom `bottomFraction` of the frame is considered,
///   * adjacent observations on a similar baseline are joined into a
///     line with single spaces,
///   * "You" / known-junk lines (toolbar labels) are filtered later by
///     the OCR pipeline if needed.
public struct CaptionExtractor {
    public let bottomFraction: Double
    public let minimumConfidence: Float

    public init(bottomFraction: Double = 0.30, minimumConfidence: Float = 0.4) {
        self.bottomFraction = bottomFraction
        self.minimumConfidence = minimumConfidence
    }

    /// Vision's coordinate system has origin at bottom-left and Y in
    /// `[0, 1]`. So "bottom 30% of the screen" means
    /// `boundingBox.minY < bottomFraction`.
    public func extract(from observations: [VNRecognizedTextObservation]) -> String {
        let candidates = observations.compactMap { obs -> (String, CGRect)? in
            guard obs.boundingBox.minY < bottomFraction else { return nil }
            guard let top = obs.topCandidates(1).first else { return nil }
            guard top.confidence >= minimumConfidence else { return nil }
            let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return (trimmed, obs.boundingBox)
        }

        // Sort top-to-bottom (Vision Y is bottom-up), then left-to-right.
        let sorted = candidates.sorted { lhs, rhs in
            // Higher minY = closer to top of bottom region; we want top-down.
            if abs(lhs.1.minY - rhs.1.minY) > 0.02 {
                return lhs.1.minY > rhs.1.minY
            }
            return lhs.1.minX < rhs.1.minX
        }

        // Group same-baseline observations into single lines.
        var lines: [String] = []
        var currentLineY: CGFloat = -1
        var currentLineParts: [String] = []
        let baselineTolerance: CGFloat = 0.015

        for (text, box) in sorted {
            if currentLineY < 0 || abs(box.minY - currentLineY) <= baselineTolerance {
                currentLineParts.append(text)
                if currentLineY < 0 { currentLineY = box.minY }
            } else {
                if !currentLineParts.isEmpty {
                    lines.append(currentLineParts.joined(separator: " "))
                }
                currentLineParts = [text]
                currentLineY = box.minY
            }
        }
        if !currentLineParts.isEmpty {
            lines.append(currentLineParts.joined(separator: " "))
        }

        return lines.joined(separator: " ")
    }
}
