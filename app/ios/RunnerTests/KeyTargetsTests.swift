import XCTest

/// The keys' invisible tap areas (Arpit, 2026-12-11: "apple increases the key
/// tap area based on suggestion so typing feels really smooth while ours
/// still feel jammy"). Runs shared/typing/key-targets.json — the Android
/// JUnit suite runs the same file — plus the real board's geometry.
final class KeyTargetsTests: XCTestCase {

    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private struct Cases: Decodable {
        struct Target: Decodable {
            let name: String, on: String, dx: CGFloat, dy: CGFloat
            let odds: [String: Float]?
            let expect: String
        }
        struct Odds: Decodable {
            let typed: String, previous: String?
            let more: String?, less: String?, none: Bool?
        }
        let targets: [Target]
        let odds: [Odds]
    }

    private func cases() throws -> Cases {
        let url = Self.repo.appendingPathComponent("shared/typing/key-targets.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    /// The plain QWERTY grid the shared cases are written against.
    private let pitch: CGFloat = 40, rowPitch: CGFloat = 54
    private let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    private let offsets: [CGFloat] = [0, 0.5, 1.5]

    private func grid() -> (centres: [CGPoint], letters: [UInt32?], names: [String]) {
        var centres: [CGPoint] = [], letters: [UInt32?] = [], names: [String] = []
        for (r, row) in rows.enumerated() {
            for (k, ch) in row.enumerated() {
                centres.append(CGPoint(x: (CGFloat(k) + 0.5 + offsets[r]) * pitch,
                                       y: (CGFloat(r) + 0.5) * rowPitch))
                letters.append(ch.unicodeScalars.first!.value)
                names.append(String(ch))
            }
        }
        return (centres, letters, names)
    }

    private func scalarOdds(_ odds: [String: Float]?) -> [UInt32: Float]? {
        odds.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.unicodeScalars.first!.value, $0.value) }) }
    }

    func testSharedTargetCases() throws {
        let g = grid()
        var failures: [String] = []
        for c in try cases().targets {
            let on = try XCTUnwrap(g.names.firstIndex(of: c.on))
            let p = CGPoint(x: g.centres[on].x + c.dx * pitch, y: g.centres[on].y + c.dy * rowPitch)
            // Plain geometry on the grid: the nearest centre.
            let base = g.centres.indices.min { a, b in
                hypot((g.centres[a].x - p.x) / pitch, (g.centres[a].y - p.y) / rowPitch)
                    < hypot((g.centres[b].x - p.x) / pitch, (g.centres[b].y - p.y) / rowPitch)
            }!
            let got = KeyTargets.resolve(point: p, base: base, centres: g.centres, letters: g.letters,
                                         odds: scalarOdds(c.odds), pitch: pitch, rowPitch: rowPitch)
            if g.names[got] != c.expect { failures.append("\(c.name): typed \(g.names[got]), wanted \(c.expect)") }
        }
        XCTAssert(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    /// Space, shift, delete and the rest never take part: a touch that plain
    /// geometry gives them is theirs, whatever the odds.
    func testOnlyLettersTakePart() {
        var g = grid()
        g.letters[1] = nil // w is "not a letter" now
        let p = CGPoint(x: g.centres[1].x + 0.4 * pitch, y: g.centres[1].y)
        let got = KeyTargets.resolve(point: p, base: 1, centres: g.centres, letters: g.letters,
                                     odds: [101: 0.9], pitch: pitch, rowPitch: rowPitch)
        XCTAssertEqual(got, 1)
    }

    /// Sweep the whole board under the strongest possible pull: no key ever
    /// loses its middle, and no touch is moved further than one key.
    func testEveryKeyKeepsItsCoreUnderAnyOdds() {
        let g = grid()
        for (i, letter) in g.letters.enumerated() {
            // Every OTHER letter as likely as can be, this one never seen.
            var odds: [UInt32: Float] = [:]
            for l in g.letters.compactMap({ $0 }) where l != letter { odds[l] = 1 }
            for fx in stride(from: -0.24 as CGFloat, through: 0.24, by: 0.04) {
                for fy in stride(from: -0.24 as CGFloat, through: 0.24, by: 0.04) {
                    let p = CGPoint(x: g.centres[i].x + fx * pitch, y: g.centres[i].y + fy * rowPitch)
                    let got = KeyTargets.resolve(point: p, base: i, centres: g.centres, letters: g.letters,
                                                 odds: odds, pitch: pitch, rowPitch: rowPitch)
                    XCTAssertEqual(got, i, "\(g.names[i]) lost its core at (\(fx), \(fy))")
                }
            }
        }
    }

    func testSharedOddsCases() throws {
        let trie = try XCTUnwrap(GlydTrie.mapped(path: Self.repo.appendingPathComponent("app/dict/en.glyd").path),
                                 "app/dict/en.glyd not built")
        let engine = TypingEngine(base: trie)
        var failures: [String] = []
        for c in try cases().odds {
            let odds = engine.nextLetterOdds(typed: c.typed, previous: c.previous)
            let label = "\"\(c.typed)\" after \(c.previous ?? "nothing")"
            if c.none == true {
                if odds != nil { failures.append("\(label): wanted no odds") }
                continue
            }
            guard let odds else { failures.append("\(label): no odds"); continue }
            let total = odds.values.reduce(0, +)
            if abs(total - 1) > 0.001 { failures.append("\(label): odds add up to \(total)") }
            if let more = c.more?.unicodeScalars.first?.value, let less = c.less?.unicodeScalars.first?.value,
               (odds[more] ?? 0) <= (odds[less] ?? 0) {
                failures.append("\(label): \(c.more!) \(odds[more] ?? 0) not above \(c.less!) \(odds[less] ?? 0)")
            }
        }
        XCTAssert(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    /// Per keystroke, on the real dictionary: well inside one frame (8 ms).
    func testOddsAreFast() throws {
        let trie = try XCTUnwrap(GlydTrie.mapped(path: Self.repo.appendingPathComponent("app/dict/en.glyd").path))
        let engine = TypingEngine(base: trie)
        let start = Date()
        for word in ["", "t", "th", "the", "w", "wh", "whe", "a", "ab", "abo"] {
            _ = engine.nextLetterOdds(typed: word, previous: "I")
        }
        XCTAssertLessThan(Date().timeIntervalSince(start) / 10, 0.008)
    }
}
