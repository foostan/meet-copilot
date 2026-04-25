import XCTest
@testable import MeetCopilotCaption

final class CaptionDeduplicatorTests: XCTestCase {

    func testFirstFrameEmitsSnapshot() {
        var d = CaptionDeduplicator()
        XCTAssertEqual(d.feed("Hello"), .snapshot(full: "Hello", diff: "Hello"))
    }

    func testGrowthEmitsFullPlusDiff() {
        var d = CaptionDeduplicator()
        _ = d.feed("Hello")
        XCTAssertEqual(
            d.feed("Hello world"),
            .snapshot(full: "Hello world", diff: "world")
        )
    }

    func testUnchangedTextIsNoop() {
        var d = CaptionDeduplicator()
        _ = d.feed("Hello world")
        XCTAssertEqual(d.feed("Hello world"), .noop)
    }

    func testCaptionScrollEmitsTailAsDiff() {
        var d = CaptionDeduplicator()
        _ = d.feed("Hello world. How are you doing today?")
        let outputs = d.feed("How are you doing today? I'm doing well.")
        XCTAssertEqual(
            outputs,
            .snapshot(
                full: "How are you doing today? I'm doing well.",
                diff: "I'm doing well."
            )
        )
    }

    func testFullReplacementHasFullDiff() {
        var d = CaptionDeduplicator()
        _ = d.feed("Hello world")
        XCTAssertEqual(
            d.feed("Completely unrelated content"),
            .snapshot(
                full: "Completely unrelated content",
                diff: "Completely unrelated content"
            )
        )
    }

    func testEmptyFrameIsNoop() {
        var d = CaptionDeduplicator()
        _ = d.feed("Hello")
        XCTAssertEqual(d.feed(""), .noop)
    }

    func testTrailingPunctuationDoesNotReEmit() {
        var d = CaptionDeduplicator()
        _ = d.feed("Hello world")
        XCTAssertEqual(d.feed("Hello world."), .noop)
    }

    func testJitterIsSuppressed() {
        var d = CaptionDeduplicator()
        _ = d.feed("Hello world how are you")
        XCTAssertEqual(d.feed("Hello vorld how are you"), .noop)
    }

    func testGrowthAfterJitterEmits() {
        var d = CaptionDeduplicator()
        _ = d.feed("Hello world")
        _ = d.feed("Hello vorld") // jitter — suppressed
        XCTAssertEqual(
            d.feed("Hello world how are you"),
            .snapshot(full: "Hello world how are you", diff: "how are you")
        )
    }

    func testWhitespaceNormalization() {
        var d = CaptionDeduplicator()
        _ = d.feed("  Hello   world ")
        XCTAssertEqual(d.feed("Hello world"), .noop)
    }
}
