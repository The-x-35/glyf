import XCTest
import CoreText
import ImageIO

/// Probe (skipped unless GLYF_ICON_SHOT is set): fits a function key's icon
/// to Apple's keyboard pixel for pixel. Candidates are glyphs of Apple's
/// private keycap font (Keycaps.ttc: shift.large, delete.wide, smiley…) or
/// text in SF Compact; each at a range of sizes, then the exact origin.
final class KeyIconFitTests: XCTestCase {
    func testFitIcon() throws {
        let env = ProcessInfo.processInfo.environment
        guard let shotPath = env["GLYF_ICON_SHOT"], let boxesPath = env["GLYF_ICON_BOXES"],
              let keyIndex = env["GLYF_ICON_KEY"].flatMap(Int.init) else { throw XCTSkip("probe") }
        let shot = try XCTUnwrap(KeyLetterFitTests.loadGray(shotPath))
        var boxes: [(Int, Int, Int, Int)] = []
        for line in try String(contentsOfFile: boxesPath, encoding: .utf8).split(separator: "\n") where line.hasPrefix("key ") {
            let f = line.split(separator: " ").map { Int($0.dropFirst()) ?? 0 }
            if f[4] > 110 { boxes.append((f[1], f[2], f[3], f[4])) }
        }
        let b = boxes[keyIndex]
        var t = [UInt8](repeating: 0, count: b.2 * b.3)
        for y in 0..<b.3 { for x in 0..<b.2 { t[y * b.2 + x] = shot.p[(b.1 + y) * shot.w + b.0 + x] } }
        let root = env["IPHONE_SIMULATOR_ROOT"] ?? ""
        let fontFile = env["GLYF_ICON_FONTFILE"] ?? "/System/Library/Fonts/CoreUI/Keycaps.ttc"
        let descs = try XCTUnwrap(CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: root + fontFile) as CFURL) as? [CTFontDescriptor])
        let glyphNames = (env["GLYF_ICON_GLYPHS"] ?? "shift.large").split(separator: ",").map(String.init)
        let text = env["GLYF_ICON_TEXT"]   // fit a string instead (e.g. 123)
        let sizes = stride(from: Double(env["GLYF_ICON_MIN"] ?? "14")!, through: Double(env["GLYF_ICON_MAX"] ?? "30")!, by: Double(env["GLYF_ICON_STEP"] ?? "0.25")!).map { CGFloat($0) }
        func variations(_ d: CTFontDescriptor) -> [CTFontDescriptor] {
            guard let w = env["GLYF_ICON_WGHT"] else { return [d] }
            return w.split(separator: ",").map { CTFontDescriptorCreateCopyWithVariation(d, 0x77676874 as CFNumber, CGFloat(Double($0)!)) }
        }
        func render(_ font: CTFont, _ glyph: CGGlyph?, x: CGFloat, y: CGFloat) -> [UInt8] {
            var px = [UInt8](repeating: 255, count: b.2 * b.3)
            let ctx = CGContext(data: &px, width: b.2, height: b.3, bitsPerComponent: 8, bytesPerRow: b.2,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            ctx.setAllowsFontSubpixelPositioning(true); ctx.setShouldSubpixelPositionFonts(true)
            ctx.setAllowsFontSubpixelQuantization(false); ctx.setShouldSubpixelQuantizeFonts(false)
            ctx.setFillColor(gray: 0, alpha: 1)
            if let g = glyph {
                var gl = g; var pos = CGPoint(x: x, y: CGFloat(b.3) - y)
                CTFontDrawGlyphs(font, &gl, &pos, 1, ctx)
            } else if let text {
                let attr = NSAttributedString(string: text, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
                ctx.textPosition = CGPoint(x: x, y: CGFloat(b.3) - y)
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            }
            return px
        }
        func err(_ r: [UInt8]) -> (Int, Int, Int) {
            var e = 0, n = 0, mx = 0
            for y in 6..<(b.3 - 6) { for x in 6..<(b.2 - 6) {
                let d = abs(Int(t[y * b.2 + x]) - Int(r[y * b.2 + x])); e += d; mx = max(mx, d); if d > 0 { n += 1 } } }
            return (e, n, mx)
        }
        func centroid(_ p: [UInt8]) -> (CGFloat, CGFloat) {
            var sx = 0.0, sy = 0.0, s = 0.0
            for y in 6..<(b.3 - 6) { for x in 6..<(b.2 - 6) { let m = Double(255 - Int(p[y * b.2 + x])); sx += m * Double(x); sy += m * Double(y); s += m } }
            return s == 0 ? (0, 0) : (CGFloat(sx / s), CGFloat(sy / s))
        }
        var results: [(String, Int, Int, Int, CGFloat, CGFloat)] = []
        let ct = centroid(t)
        for (di, d0) in descs.enumerated() { for d in variations(d0) {
            for name in (text == nil ? glyphNames : ["<text>"]) { for S in sizes {
                let font = CTFontCreateWithFontDescriptor(d, S * 3, nil)
                let glyph: CGGlyph? = text == nil ? CTFontGetGlyphWithName(font, name as CFString) : nil
                if text == nil, glyph == 0 { continue }
                var x: CGFloat = CGFloat(b.2) / 3, y: CGFloat = CGFloat(b.3) * 0.65
                let cr = centroid(render(font, glyph, x: x, y: y))
                x += ct.0 - cr.0; y += ct.1 - cr.1
                var best = (e: Int.max, n: 0, mx: 0, x: x, y: y)
                for step in [0.5, 0.1, 0.02] as [CGFloat] {
                    let cx = best.e == Int.max ? x : best.x, cy = best.e == Int.max ? y : best.y
                    for i in -4...4 { for j in -4...4 {
                        let (e, n, mx) = err(render(font, glyph, x: cx + CGFloat(i) * step, y: cy + CGFloat(j) * step))
                        if e < best.e { best = (e, n, mx, cx + CGFloat(i) * step, cy + CGFloat(j) * step) }
                    }}
                }
                let face = CTFontDescriptorCopyAttribute(d0, kCTFontNameAttribute) as? String ?? "\(di)"
                let wv = (CTFontDescriptorCopyAttribute(d, kCTFontVariationAttribute) as? [NSNumber: NSNumber])?.values.map { "\($0)" }.joined(separator: "/") ?? ""
                results.append(("\(face)\(wv.isEmpty ? "" : " w" + wv) \(name) size \(S)", best.e, best.n, best.mx, best.x, best.y))
            }}
        }}
        for r in results.sorted(by: { $0.1 < $1.1 }).prefix(Int(env["GLYF_ICON_TOP"] ?? "5") ?? 5) {
            print(String(format: "ICON %@: err %d differing px %d max %d origin %.3f,%.3f", r.0, r.1, r.2, r.3, r.4, r.5))
        }
    }

    /// The same fit for an SF Symbol: point size, weight, scale and origin.
    func testFitSymbol() throws {
        let env = ProcessInfo.processInfo.environment
        guard let shotPath = env["GLYF_ICON_SHOT"], let boxesPath = env["GLYF_ICON_BOXES"],
              let keyIndex = env["GLYF_ICON_KEY"].flatMap(Int.init), let symbol = env["GLYF_ICON_SYMBOL"] else { throw XCTSkip("probe") }
        let shot = try XCTUnwrap(KeyLetterFitTests.loadGray(shotPath))
        var boxes: [(Int, Int, Int, Int)] = []
        for line in try String(contentsOfFile: boxesPath, encoding: .utf8).split(separator: "\n") where line.hasPrefix("key ") {
            let f = line.split(separator: " ").map { Int($0.dropFirst()) ?? 0 }
            if f[4] > 110 { boxes.append((f[1], f[2], f[3], f[4])) }
        }
        let b = boxes[keyIndex]
        var t = [UInt8](repeating: 0, count: b.2 * b.3)
        for y in 0..<b.3 { for x in 0..<b.2 { t[y * b.2 + x] = shot.p[(b.1 + y) * shot.w + b.0 + x] } }
        let sizes = stride(from: Double(env["GLYF_ICON_MIN"] ?? "16")!, through: Double(env["GLYF_ICON_MAX"] ?? "24")!, by: Double(env["GLYF_ICON_STEP"] ?? "0.25")!).map { CGFloat($0) }
        let weights: [(String, UIImage.SymbolWeight)] = [("ultraLight", .ultraLight), ("thin", .thin), ("light", .light), ("regular", .regular), ("medium", .medium), ("semibold", .semibold), ("bold", .bold)]
        let names = symbol.split(separator: ",").map(String.init)
        func render(_ img: UIImage, x: CGFloat, y: CGFloat) -> [UInt8] {
            var px = [UInt8](repeating: 255, count: b.2 * b.3)
            let ctx = CGContext(data: &px, width: b.2, height: b.3, bitsPerComponent: 8, bytesPerRow: b.2,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            ctx.translateBy(x: 0, y: CGFloat(b.3)); ctx.scaleBy(x: 3, y: -3)
            UIGraphicsPushContext(ctx)
            img.draw(at: CGPoint(x: x / 3, y: y / 3))
            UIGraphicsPopContext()
            return px
        }
        func err(_ r: [UInt8]) -> (Int, Int, Int) {
            var e = 0, n = 0, mx = 0
            for y in 6..<(b.3 - 6) { for x in 6..<(b.2 - 6) {
                let d = abs(Int(t[y * b.2 + x]) - Int(r[y * b.2 + x])); e += d; mx = max(mx, d); if d > 0 { n += 1 } } }
            return (e, n, mx)
        }
        func centroid(_ p: [UInt8]) -> (CGFloat, CGFloat) {
            var sx = 0.0, sy = 0.0, s = 0.0
            for y in 6..<(b.3 - 6) { for x in 6..<(b.2 - 6) { let m = Double(255 - Int(p[y * b.2 + x])); sx += m * Double(x); sy += m * Double(y); s += m } }
            return s == 0 ? (0, 0) : (CGFloat(sx / s), CGFloat(sy / s))
        }
        let ct = centroid(t)
        var results: [(String, Int, Int, Int, CGFloat, CGFloat)] = []
        for name in names { for (wn, w) in weights { for S in sizes {
            guard let img = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: S, weight: w))?
                .withTintColor(.black, renderingMode: .alwaysOriginal) else { continue }
            var x = CGFloat(b.2) / 2 - img.size.width * 1.5, y = CGFloat(b.3) / 2 - img.size.height * 1.5
            let cr = centroid(render(img, x: x, y: y)); x += ct.0 - cr.0; y += ct.1 - cr.1
            var best = (e: Int.max, n: 0, mx: 0, x: x, y: y)
            for step in [0.5, 0.1, 0.02] as [CGFloat] {
                let cx = best.e == Int.max ? x : best.x, cy = best.e == Int.max ? y : best.y
                for i in -4...4 { for j in -4...4 {
                    let (e, n, mx) = err(render(img, x: cx + CGFloat(i) * step, y: cy + CGFloat(j) * step))
                    if e < best.e { best = (e, n, mx, cx + CGFloat(i) * step, cy + CGFloat(j) * step) }
                }}
            }
            results.append(("\(name) \(wn) \(S) img \(img.size.width)x\(img.size.height)", best.e, best.n, best.mx, best.x, best.y))
        }}}
        for r in results.sorted(by: { $0.1 < $1.1 }).prefix(Int(env["GLYF_ICON_TOP"] ?? "5") ?? 5) {
            print(String(format: "SYMBOL %@: err %d differing px %d max %d top-left %.3f,%.3f px", r.0, r.1, r.2, r.3, r.4, r.5))
        }
    }
}
