import XCTest
import CoreText

/// Probe (skipped unless GLYF_SYM_SHOT is set): for each key of Apple's 123
/// or #+= page, finds which of the two letter faces (or a label face) and
/// which whole-pixel glyph origin reproduce Apple's pixels. GLYF_SYM_CHARS
/// lists one label per key box, "|"-separated, "_" to skip a box.
final class KeySymbolFitTests: XCTestCase {
    func testFitSymbols() throws {
        let env = ProcessInfo.processInfo.environment
        guard let shotPath = env["GLYF_SYM_SHOT"], let boxesPath = env["GLYF_SYM_BOXES"],
              let chars = env["GLYF_SYM_CHARS"] else { throw XCTSkip("probe") }
        let shot = try XCTUnwrap(KeyLetterFitTests.loadGray(shotPath))
        var boxes: [(Int, Int, Int, Int)] = []
        for line in try String(contentsOfFile: boxesPath, encoding: .utf8).split(separator: "\n") where line.hasPrefix("key ") {
            let f = line.split(separator: " ").map { Int($0.dropFirst()) ?? 0 }
            if f[4] > 110 { boxes.append((f[1], f[2], f[3], f[4])) }
        }
        let labels = chars.components(separatedBy: env["GLYF_SYM_SEP"] ?? "|")
        let root = env["IPHONE_SIMULATOR_ROOT"] ?? ""
        let descs = try XCTUnwrap(CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: root + "/System/Library/Fonts/Core/SFCompact.ttf") as CFURL) as? [CTFontDescriptor])
        let base = descs.first { (CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String) == ".SFCompact-Regular" } ?? descs[0]
        func face(_ w: CGFloat, _ g: CGFloat, _ s: CGFloat, caseOn: Bool = false) -> CTFont {
            var d = CTFontDescriptorCreateCopyWithVariation(base, 0x77676874 as CFNumber, w)
            d = CTFontDescriptorCreateCopyWithVariation(d, 0x47524144 as CFNumber, g)
            if caseOn {
                d = CTFontDescriptorCreateCopyWithAttributes(d, [kCTFontFeatureSettingsAttribute:
                    [[kCTFontOpenTypeFeatureTag: "case", kCTFontOpenTypeFeatureValue: 1]]] as CFDictionary)
            }
            return CTFontCreateWithFontDescriptor(d, s * 3, nil)
        }
        var faces: [(String, CTFont)] = [("lower25", face(350.524, 456.8161, 25)), ("upper23", face(457.8999, 400, 23)),
                                         ("lower25case", face(350.524, 456.8161, 25, caseOn: true)),
                                         ("upper23case", face(457.8999, 400, 23, caseOn: true))]
        for spec in (env["GLYF_SYM_FACES"] ?? "").split(separator: ";") {
            let p = spec.split(separator: ",").map { CGFloat(Double($0)!) }
            faces.append(("w\(p[0])g\(p[1])s\(p[2])c\(p.count > 3 && p[3] > 0 ? 1 : 0)", face(p[0], p[1], p[2], caseOn: p.count > 3 && p[3] > 0)))
        }
        for (k, alts) in labels.enumerated() where alts != "_" && k < boxes.count {
            let b = boxes[k]
            var t = [UInt8](repeating: 0, count: b.2 * b.3)
            for y in 0..<b.3 { for x in 0..<b.2 { t[y * b.2 + x] = shot.p[(b.1 + y) * shot.w + b.0 + x] } }
            func err(_ r: [UInt8]) -> (Int, Int) {
                var e = 0, n = 0
                for y in 8..<(b.3 - 8) { for x in 8..<(b.2 - 8) {
                    let d = abs(Int(t[y * b.2 + x]) - Int(r[y * b.2 + x])); e += d; if d > 0 { n += 1 } } }
                return (e, n)
            }
            func centroid(_ p: [UInt8]) -> (Double, Double) {
                var sx = 0.0, sy = 0.0, s = 0.0
                for y in 8..<(b.3 - 8) { for x in 8..<(b.2 - 8) { let m = Double(255 - Int(p[y * b.2 + x])); sx += m * Double(x); sy += m * Double(y); s += m } }
                return s == 0 ? (0, 0) : (sx / s, sy / s)
            }
            var best = (name: "", e: Int.max, n: 0, x: 0, y: 0)
            var label = ""
            for alt in alts.components(separatedBy: "¦") { for (name, font) in faces {
                let label0 = alt
                let r0 = KeyLetterFitTests.render(label0, font: font, w: b.2, h: b.3, bx: 30, by: 84)
                let ct = centroid(t), cr = centroid(r0)
                let x0 = 30 + Int((ct.0 - cr.0).rounded()), y0 = 84 + Int((ct.1 - cr.1).rounded())
                for x in (x0 - 4)...(x0 + 4) { for y in (y0 - 4)...(y0 + 4) {
                    let (e, n) = err(KeyLetterFitTests.render(label0, font: font, w: b.2, h: b.3, bx: CGFloat(x), by: CGFloat(y)))
                    if e < best.e { best = (name, e, n, x, y); label = label0 }
                }}
            }}
            print("SYM \(label) key\(k) face \(best.name) x \(best.x) base \(best.y) err \(best.e) px \(best.n)")
        }
    }
}
