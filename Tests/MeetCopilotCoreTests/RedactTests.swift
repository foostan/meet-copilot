import XCTest
@testable import MeetCopilotCore

final class RedactTests: XCTestCase {
    func testRedactsAnthropicKey() {
        let scrubbed = Redact.scrub("error: sk-ant-aaaaaaaaaaaaaaaaaaaaaaaaaaaa failed")
        XCTAssertFalse(scrubbed.contains("sk-ant-aaaa"))
        XCTAssertTrue(scrubbed.contains("<redacted>"))
    }

    func testRedactsBearerToken() {
        let scrubbed = Redact.scrub("Authorization: Bearer abcdefghijklmnopqrstuvwxyz1234")
        XCTAssertTrue(scrubbed.contains("<redacted>"))
        XCTAssertFalse(scrubbed.contains("abcdefghij"))
    }

    func testLeavesShortStringsAlone() {
        let s = "user said hello"
        XCTAssertEqual(Redact.scrub(s), s)
    }
}
