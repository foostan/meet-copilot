import XCTest
@testable import MeetCopilotLLM

final class SSEParserTests: XCTestCase {
    func testParsesSingleDataEvent() {
        var p = SSEParser()
        let events = p.feed("data: {\"a\":1}\n\n")
        XCTAssertEqual(events.count, 1)
        if case .data(let s) = events[0] {
            XCTAssertEqual(s, "{\"a\":1}")
        } else {
            XCTFail("expected data event")
        }
    }

    func testHandlesDoneSentinel() {
        var p = SSEParser()
        let events = p.feed("data: [DONE]\n\n")
        XCTAssertEqual(events.count, 1)
        if case .done = events[0] {} else { XCTFail("expected done") }
    }

    func testSplitChunksAreReassembled() {
        var p = SSEParser()
        let first = p.feed("data: {\"a\":")
        XCTAssertTrue(first.isEmpty)
        let second = p.feed("1}\n\n")
        XCTAssertEqual(second.count, 1)
        if case .data(let s) = second[0] {
            XCTAssertEqual(s, "{\"a\":1}")
        }
    }

    func testIgnoresComments() {
        var p = SSEParser()
        let events = p.feed(": keep-alive\n\ndata: hi\n\n")
        XCTAssertEqual(events.count, 1)
        if case .data(let s) = events[0] {
            XCTAssertEqual(s, "hi")
        }
    }

    func testMultilineDataConcatenated() {
        var p = SSEParser()
        let events = p.feed("data: line1\ndata: line2\n\n")
        XCTAssertEqual(events.count, 1)
        if case .data(let s) = events[0] {
            XCTAssertEqual(s, "line1\nline2")
        }
    }
}
