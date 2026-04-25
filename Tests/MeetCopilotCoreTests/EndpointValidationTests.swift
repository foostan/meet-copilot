import XCTest
@testable import MeetCopilotCore

final class EndpointValidationTests: XCTestCase {
    func testAcceptsHTTPS() throws {
        try EndpointValidation.validate(URL(string: "https://api.anthropic.com/v1/chat")!)
    }

    func testAcceptsWSS() throws {
        try EndpointValidation.validate(URL(string: "wss://api.deepgram.com/v1/listen")!)
    }

    func testRejectsHTTP() {
        XCTAssertThrowsError(try EndpointValidation.validate(URL(string: "http://api.example.com")!))
    }

    func testRejectsWS() {
        XCTAssertThrowsError(try EndpointValidation.validate(URL(string: "ws://api.example.com")!))
    }
}
