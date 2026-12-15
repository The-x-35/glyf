import CryptoKit
import XCTest

/// The keyboard's plan is the server's (15 Dec 2026), never the settings
/// file's. `ticket` was signed by server/src/lib/planTicket.ts with a
/// throwaway key whose public half is `testKey`: the format both sides speak.
final class ServerPlanTests: XCTestCase {
    let testKey = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEVcpuLz5lpr+fvSGSTg9oJeRtxIp1p9SMvRPqY9cQvSSCyiepaw5RbclYDepC+M4WJzyJnCYpgWUQeUw5b0hi6Q=="
    let ticket = "eyJwIjoicGx1cyIsImQiOiJ0ZXN0LXBob25lIiwiaWF0IjoxODAwMDAwMDAwMDAwLCJleHAiOjE4MDAyNTkyMDAwMDB9.MEUCIQDdnl5QLY3TJMBx3sSn_XK5FHN9FOau17Fo8sXnPzX8_AIgYqsW1nJL2hiFXjMyqaVC3AKhxNyLv-lZR1Ho-YKwdHU"
    let signedAt = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        ServerPlan.store = UserDefaults(suiteName: "ServerPlanTests")!
        ServerPlan.reset()
        ServerPlan.appTicket = { nil }
    }

    override func tearDown() {
        ServerPlan.reset()
        ServerPlan.store = .standard
        ServerPlan.appTicket = { SettingsStore.current.planTicket }
    }

    func testReadsTheServersTicket() {
        XCTAssertEqual(ServerPlan.plan(inTicket: ticket, deviceId: "test-phone", now: signedAt.addingTimeInterval(1), key: testKey), "plus")
    }

    func testOnlyForItsPhoneAndOnlyForThreeDays() {
        XCTAssertNil(ServerPlan.plan(inTicket: ticket, deviceId: "other-phone", now: signedAt, key: testKey))
        XCTAssertNil(ServerPlan.plan(inTicket: ticket, deviceId: "test-phone", now: signedAt.addingTimeInterval(3 * 86400), key: testKey))
    }

    func testAChangedPlanFailsTheSignature() {
        let parts = ticket.split(separator: ".")
        var head = String(parts[0]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while head.count % 4 != 0 { head += "=" }
        let body = String(data: Data(base64Encoded: head)!, encoding: .utf8)!.replacingOccurrences(of: "\"plus\"", with: "\"max\"")
        let forged = Data(body.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "") + "." + parts[1]
        XCTAssertNil(ServerPlan.plan(inTicket: forged, deviceId: "test-phone", now: signedAt, key: testKey))
        XCTAssertNil(ServerPlan.plan(inTicket: "max", deviceId: "test-phone", now: signedAt, key: testKey))
    }

    func testAnotherKeysTicketIsNotGlyfs() {
        ServerPlan.appTicket = { self.ticket }
        XCTAssertNil(ServerPlan.plan(inTicket: ticket, deviceId: "test-phone", now: signedAt))
        XCTAssertEqual(ServerPlan.current(deviceId: "test-phone", now: signedAt), "free")
    }

    func testSettingsPlanUnlocksNothing() {
        XCTAssertEqual(ServerPlan.current(deviceId: "test-phone"), "free")
        XCTAssertFalse(Entitlements.allows(plan: ServerPlan.current(deviceId: "test-phone"), "search"))
    }

    func testTheLiveAnswerCounts() {
        XCTAssertTrue(ServerPlan.adopt(plan: "max", ticket: nil, deviceId: "test-phone"))
        XCTAssertEqual(ServerPlan.current(deviceId: "test-phone"), "max")
        XCTAssertFalse(ServerPlan.adopt(plan: "max", ticket: nil, deviceId: "test-phone"))
        XCTAssertTrue(ServerPlan.adopt(plan: "free", ticket: nil, deviceId: "test-phone"))
        XCTAssertFalse(Entitlements.allows(plan: ServerPlan.current(deviceId: "test-phone"), "search"))
    }

    func testABadTicketIsNotKept() {
        ServerPlan.adopt(plan: nil, ticket: "not.a-ticket", deviceId: "test-phone")
        XCTAssertNil(ServerPlan.store.string(forKey: ServerPlan.ticketKey))
    }
}
