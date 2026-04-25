import XCTest
@testable import MeetCopilotCore

final class APIKeyTests: XCTestCase {
    func testDescriptionIsRedacted() {
        let key = APIKey("sk-ant-supersecretvalue1234567890")
        XCTAssertFalse(String(describing: key).contains("supersecret"))
        XCTAssertFalse(String(reflecting: key).contains("supersecret"))
        XCTAssertEqual(key.description, "APIKey(<redacted>)")
    }

    func testRawAccessReturnsValue() {
        let key = APIKey("abc")
        XCTAssertEqual(key.raw, "abc")
        XCTAssertFalse(key.isEmpty)
        XCTAssertTrue(APIKey("").isEmpty)
    }

    func testCodableRoundTrip() throws {
        let key = APIKey("token-xyz")
        let data = try JSONEncoder().encode(key)
        let decoded = try JSONDecoder().decode(APIKey.self, from: data)
        XCTAssertEqual(decoded.raw, key.raw)
    }
}
