import XCTest

/// Bring your own AI: the keyboard reads bridge/byok.json, which the app
/// writes when the person connects their OpenRouter account, and sends the
/// key as X-Glyf-OpenRouter-Key. BYOKTest.kt is Android's twin.
final class BYOKTests: XCTestCase {

    private let key = "sk-or-v1-" + String(repeating: "ab12", count: 16)
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("byok-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func write(_ json: String) throws {
        try Data(json.utf8).write(to: dir.appendingPathComponent(BYOK.fileName))
    }

    func testKeyFormat() {
        XCTAssertTrue(BYOK.isOpenRouterKey(key))
        XCTAssertFalse(BYOK.isOpenRouterKey("sk-ant-api03-abcdefghijkl"))
        XCTAssertFalse(BYOK.isOpenRouterKey("sk-or-"))
        XCTAssertFalse(BYOK.isOpenRouterKey(" \(key)"))
    }

    func testHeaderFromTheAppsFile() throws {
        try write("{\"provider\":\"openrouter\",\"key\":\"\(key)\"}")
        let header = try XCTUnwrap(BYOK.header(in: dir))
        XCTAssertEqual(header.name, "X-Glyf-OpenRouter-Key")
        XCTAssertEqual(header.value, key)
    }

    func testNoHeaderWithoutAValidFile() throws {
        XCTAssertNil(BYOK.header(in: dir))
        XCTAssertNil(BYOK.header(in: nil))
        try write("{\"provider\":\"openrouter\",\"key\":\"sk-ant-api03-abcdefghijkl\"}")
        XCTAssertNil(BYOK.header(in: dir))
        try write("{\"provider\":\"other\",\"key\":\"\(key)\"}")
        XCTAssertNil(BYOK.header(in: dir))
        try write("not json")
        XCTAssertNil(BYOK.header(in: dir))
    }

    /// Any provider's own key (16 Dec 2026).
    func testOtherProvidersKeys() throws {
        let anthropic = "sk-ant-api03-" + String(repeating: "b", count: 40)
        let gemini = "AQ.Ab8RN6" + String(repeating: "e", count: 44)
        XCTAssertEqual(BYOK.provider(of: "sk-or-v1-" + String(repeating: "a", count: 64)), "openrouter")
        XCTAssertEqual(BYOK.provider(of: anthropic), "anthropic")
        XCTAssertEqual(BYOK.provider(of: "sk-proj-" + String(repeating: "c", count: 48)), "openai")
        XCTAssertEqual(BYOK.provider(of: "AIza" + String(repeating: "d", count: 35)), "gemini")
        XCTAssertEqual(BYOK.provider(of: gemini), "gemini")
        XCTAssertNil(BYOK.provider(of: "not-a-key"))
        XCTAssertEqual(BYOK.key(fromJSON: Data(#"{"provider":"anthropic","key":"\#(anthropic)"}"#.utf8)), anthropic)
        XCTAssertNil(BYOK.key(fromJSON: Data(#"{"provider":"openai","key":"\#(anthropic)"}"#.utf8)))
    }

    /// Max only (19 Dec 2026): the key goes out on Max and on no other plan.
    func testOnlyMaxSendsTheKey() throws {
        try write("{\"provider\":\"openrouter\",\"key\":\"\(key)\"}")
        let own = BYOK.header(in: dir)
        XCTAssertEqual(BYOK.header(plan: "max", key: own)?.value, key)
        for plan in ["plus", "free", nil, "Max"] as [String?] {
            XCTAssertNil(BYOK.header(plan: plan, key: own), plan ?? "nil")
        }
        XCTAssertNil(BYOK.header(plan: "max", key: nil))
    }
}
