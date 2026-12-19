import XCTest

/// Free vs paid (Arpit, 2026-12-13): shared/plans/features.json, which
/// EntitlementsTest.kt runs on Android too.
final class EntitlementsTests: XCTestCase {

    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func features() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("shared/plans/features.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testSharedCases() throws {
        let cases = try XCTUnwrap(try features()["cases"] as? [[String: Any]])
        for c in cases {
            let plan = c["plan"] as? String
            let id = c["id"] as! String
            XCTAssertEqual(Entitlements.allows(plan: plan, id), c["allowed"] as! Bool, "\(plan ?? "nil") \(id)")
        }
    }

    func testListsMatchTheSharedFile() throws {
        let f = try features()
        let tools = try XCTUnwrap(f["tools"] as? [String: [String]])
        let feats = try XCTUnwrap(f["features"] as? [String: [String]])
        XCTAssertEqual(Entitlements.freeTools, Set(tools["free"]!))
        XCTAssertEqual(Entitlements.freeFeatures, Set(feats["free"]!))
        for id in tools["paid"]! + feats["paid"]! {
            XCTAssertFalse(Entitlements.allows(plan: "free", id), id)
            XCTAssertTrue(Entitlements.allows(plan: "plus", id), id)
        }
        // Max's own list (19 Dec 2026): your own AI, Talk to us, early access.
        let max = try XCTUnwrap(f["max"] as? [String])
        XCTAssertEqual(Entitlements.maxOnly, Set(max))
        for id in max {
            XCTAssertTrue(Entitlements.allows(plan: "max", id), id)
            XCTAssertFalse(Entitlements.allows(plan: "plus", id), id)
            XCTAssertFalse(Entitlements.allows(plan: "free", id), id)
            XCTAssertFalse(Entitlements.allows(plan: nil, id), id)
        }
    }

    /// A held key on free: a key bound to the Vault opens it; the Calendar,
    /// Translate or a skill show the Plus card (13 Dec: "set keys not working").
    func testHeldKeysGoToTheirTool() {
        XCTAssertEqual(Entitlements.bindingTool("surface:vault"), "vault")
        XCTAssertEqual(Entitlements.bindingTool("connector:calendar"), "calendar")
        XCTAssertEqual(Entitlements.bindingTool("connector:meet"), "calendar")
        XCTAssertEqual(Entitlements.bindingTool("surface:translate-hud"), "translate")
        XCTAssertEqual(Entitlements.bindingTool("skill-123"), "glyfs")
        XCTAssertTrue(Entitlements.allows(plan: "free", Entitlements.bindingTool("surface:vault")))
        XCTAssertFalse(Entitlements.allows(plan: "free", Entitlements.bindingTool("connector:calendar")))
        XCTAssertTrue(Entitlements.allows(plan: "plus", Entitlements.bindingTool("connector:calendar")))
    }

    /// Free keeps its own tools' chips: sums (32-4 = 28) and vault details.
    func testFreeStripKeepsSumsAndDetails() {
        XCTAssertEqual(Entitlements.freeChipKinds, ["calc", "vault"])
    }
}
