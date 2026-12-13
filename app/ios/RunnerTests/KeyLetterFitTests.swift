import XCTest
import CoreText
import ImageIO

/// Probe (skipped unless GLYF_FIT_SHOT is set): fits the letter face, size,
/// weight, grade and exact glyph origin to Apple's own keys, pixel for pixel,
/// rendering with iOS's text engine on the simulator. Inputs: a simulator
/// screenshot of Apple's keyboard (GLYF_FIT_SHOT) and the key boxes
/// keyaudit printed for it (GLYF_FIT_BOXES).
final class KeyLetterFitTests: XCTestCase {
    struct Gray { let w: Int; let h: Int; var p: [UInt8] }

    static func loadGray(_ path: String) -> Gray? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        var px = [UInt8](repeating: 0, count: cg.width * cg.height)
        let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return Gray(w: cg.width, h: cg.height, p: px)
    }

    static func render(_ s: String, font: CTFont, w: Int, h: Int, bx: CGFloat, by: CGFloat) -> [UInt8] {
        var px = [UInt8](repeating: 255, count: w * h)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        ctx.setAllowsFontSubpixelPositioning(true); ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSubpixelQuantization(false); ctx.setShouldSubpixelQuantizeFonts(false)
        ctx.setFillColor(gray: 0, alpha: 1)
        let attr = NSAttributedString(string: s, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
        ctx.textPosition = CGPoint(x: bx, y: CGFloat(h) - by)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        return px
    }

    func testFitLetters() throws {
        let env = ProcessInfo.processInfo.environment
        guard let shotPath = env["GLYF_FIT_SHOT"], let boxesPath = env["GLYF_FIT_BOXES"] else { throw XCTSkip("probe") }
        let shot = try XCTUnwrap(Self.loadGray(shotPath))
        var boxes: [(Int, Int, Int, Int)] = []
        for line in try String(contentsOfFile: boxesPath, encoding: .utf8).split(separator: "\n") where line.hasPrefix("key ") {
            let f = line.split(separator: " ").map { Int($0.dropFirst()) ?? 0 }
            if f[4] > 110 { boxes.append((f[1], f[2], f[3], f[4])) }
        }
        let letters = Array(env["GLYF_FIT_LETTERS"] ?? "qwertyuiopasdfghjklzxcvbnm")
        let only = Set(env["GLYF_FIT_ONLY"] ?? "oneah")
        let letterIdx = Array(0..<19) + Array(20..<27)
        let root = env["IPHONE_SIMULATOR_ROOT"] ?? ""
        let descs = try XCTUnwrap(CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: root + "/System/Library/Fonts/Core/SFCompact.ttf") as CFURL) as? [CTFontDescriptor])
        let base = descs.first { (CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String) == ".SFCompact-Regular" } ?? descs[0]
        func list(_ k: String, _ d: String) -> [CGFloat] { (env[k] ?? d).split(separator: ",").map { CGFloat(Double($0)!) } }
        let sizes = list("GLYF_FIT_SIZES", "24.95,25.0,25.03,25.06")
        let weights = list("GLYF_FIT_WEIGHTS", "400,410,420,430")
        let grades = list("GLYF_FIT_GRADES", "400,422")
        func crop(_ b: (Int, Int, Int, Int)) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: b.2 * b.3)
            for y in 0..<b.3 { for x in 0..<b.2 { out[y * b.2 + x] = shot.p[(b.1 + y) * shot.w + b.0 + x] } }
            return out
        }
        func err(_ a: [UInt8], _ b: [UInt8], w: Int, h: Int) -> (Int, Int, Int) {
            var e = 0, n = 0, mx = 0
            for y in 8..<(h - 8) { for x in 8..<(w - 8) {
                let d = abs(Int(a[y * w + x]) - Int(b[y * w + x])); e += d; mx = max(mx, d); if d > 0 { n += 1 } } }
            return (e, n, mx)
        }
        func centroid(_ p: [UInt8], w: Int, h: Int) -> (Double, Double) {
            var sx = 0.0, sy = 0.0, s = 0.0
            for y in 8..<(h - 8) { for x in 8..<(w - 8) { let m = Double(255 - Int(p[y * w + x])); sx += m * Double(x); sy += m * Double(y); s += m } }
            return (sx / s, sy / s)
        }
        var results: [(String, Int)] = []
        for G in grades { for W in weights { for S in sizes {
            var d = CTFontDescriptorCreateCopyWithVariation(base, 0x77676874 as CFNumber, W)
            d = CTFontDescriptorCreateCopyWithVariation(d, 0x47524144 as CFNumber, G)
            let font = CTFontCreateWithFontDescriptor(d, S * 3, nil)
            var total = 0, totalN = 0, worst = 0
            var rows: [String] = []
            for (li, ch) in letters.enumerated() where only.contains(ch) {
                let b = boxes[letterIdx[li]]
                let t = crop(b)
                var bx = CGFloat(b.2) / 2 - 15, by = CGFloat(b.3) * 0.62
                let r0 = Self.render(String(ch), font: font, w: b.2, h: b.3, bx: bx, by: by)
                let ct = centroid(t, w: b.2, h: b.3), cr = centroid(r0, w: b.2, h: b.3)
                bx += CGFloat(ct.0 - cr.0); by += CGFloat(ct.1 - cr.1)
                var best = (e: Int.max, n: 0, mx: 0, x: bx, y: by)
                for step in [0.5, 0.1, 0.02, 0.005] as [CGFloat] {
                    let cx = best.e == Int.max ? bx : best.x, cy = best.e == Int.max ? by : best.y
                    for i in -5...5 { for j in -5...5 {
                        let x = cx + CGFloat(i) * step, y = cy + CGFloat(j) * step
                        let (e, n, mx) = err(t, Self.render(String(ch), font: font, w: b.2, h: b.3, bx: x, by: y), w: b.2, h: b.3)
                        if e < best.e { best = (e, n, mx, x, y) }
                    }}
                }
                total += best.e; totalN += best.n; worst = max(worst, best.mx)
                let adv = CTFontGetAdvancesForGlyphs(font, .horizontal, [CTFontGetGlyphWithName(font, String(ch) as CFString)], nil, 1)
                var glyph = CTFontGetGlyphWithName(font, String(ch) as CFString); var bb = CGRect.zero
                CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &bb, 1)
                rows.append(String(format: "%@ err %d px %d max %d origin %.3f,%.3f keyX %d keyW %d adv %.3f inkMinX %.3f inkW %.3f",
                                   String(ch), best.e, best.n, best.mx, best.x, best.y, b.0, b.2, adv, bb.minX, bb.width))
            }
            let head = String(format: "FIT size %.3f wght %.1f grad %.1f: err %d, differing px %d, worst %d", S, W, G, total, totalN, worst)
            results.append((head + "\n   " + rows.joined(separator: "\n   "), total))
        }}}
        for r in results.sorted(by: { $0.1 < $1.1 }).prefix(Int(env["GLYF_FIT_TOP"] ?? "3") ?? 3) { print(r.0) }
    }
}
