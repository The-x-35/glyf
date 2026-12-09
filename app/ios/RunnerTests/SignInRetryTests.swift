import XCTest
@testable import Runner

/// Google's code-for-token trade gets one more try only when the connection
/// itself failed, never on Google's own answer.
final class SignInRetryTests: XCTestCase {
    func testDroppedConnectionIsRetried() {
        XCTAssertTrue(SignIn.retryable(URLError(.networkConnectionLost)))
        XCTAssertTrue(SignIn.retryable(URLError(.timedOut)))
        XCTAssertTrue(SignIn.retryable(URLError(.cannotConnectToHost)))
    }

    func testOtherFailuresAreNot() {
        XCTAssertFalse(SignIn.retryable(nil))
        XCTAssertFalse(SignIn.retryable(URLError(.notConnectedToInternet)))
        XCTAssertFalse(SignIn.retryable(URLError(.cancelled)))
        XCTAssertFalse(SignIn.retryable(NSError(domain: "x", code: 1)))
    }
}
