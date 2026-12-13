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
}
