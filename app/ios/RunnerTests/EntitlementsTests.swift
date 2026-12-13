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
    }
}
