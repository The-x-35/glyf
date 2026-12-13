import XCTest

/// The keyboard Calculator (Arpit, 2026-12-13): every case in
/// shared/calc/cases.json, which CalcEngineTest.kt runs on Android too.
final class CalcEngineTests: XCTestCase {

    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func testSharedCases() throws {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("shared/calc/cases.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(json["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 25)
        var failures: [String] = []
        for c in cases {
            let expr = c["expr"] as! String
            let degrees = c["deg"] as? Bool ?? false
            let want = c["result"] as? String
            let got = CalcEngine.evaluate(expr, degrees: degrees).flatMap(CalcEngine.format)
            if got != want { failures.append("\(expr)\(degrees ? " (deg)" : ""): \(got ?? "Error"), wanted \(want ?? "Error")") }
        }
        XCTAssert(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    func testFormatNeverShowsNegativeZero() {
        XCTAssertEqual(CalcEngine.format(-0.0), "0")
        XCTAssertEqual(CalcEngine.format(-1e-15), "0")
        XCTAssertNil(CalcEngine.format(.infinity))
        XCTAssertNil(CalcEngine.format(.nan))
    }

    func testJunkIsAnError() {
        for junk in ["", "abc", "2++", "×3", "sin", "()", "5!!x"] {
            XCTAssertNil(CalcEngine.evaluate(junk), junk)
        }
        XCTAssertNil(CalcEngine.evaluate("2.5!"), "factorial needs a whole number")
        XCTAssertNil(CalcEngine.evaluate("171!"), "171! is past a Double")
    }
}
