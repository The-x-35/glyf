import XCTest
import UIKit

/// Probe (skipped unless GLYF_LEGEND_PROBE=1): renders capitals the way a
/// key does, at several sizes and width traits, and prints each letter's ink
/// width at 3x, to match Apple's keyboard measured on the same simulator
/// (13 Dec 2026 audit: O 37, G 35, M 42, W 55, E 28, H 36 px; cap height 46).
final class KeyLegendProbeTests: XCTestCase {
    func testCapitalWidths() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GLYF_LEGEND_PROBE"] == "1")
        let letters = ["O", "G", "Q", "M", "W", "E", "H", "D", "A", "I"]
        for size in [21.5, 22.0] as [CGFloat] {
            for width in [0, -0.05, -0.1, -0.15, -0.2] as [CGFloat] {
                var desc = UIFont.systemFont(ofSize: size).fontDescriptor
                desc = desc.addingAttributes([.traits: [UIFontDescriptor.TraitKey.width: width]])
                let font = UIFont(descriptor: desc, size: size)
                let row = letters.map { l -> String in
                    let (w, h) = Self.ink(l, font: font)
                    return "\(l)\(w)x\(h)"
                }.joined(separator: " ")
                print("PROBE size \(size) width \(width): \(row)")
            }
        }
    }

    func testCandidateFaces() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GLYF_LEGEND_PROBE"] == "1")
        let caps = ["O", "G", "Q", "M", "W", "E", "H", "D", "A", "I"]
        let lower = ["o", "d", "g", "b", "p", "m", "w", "a", "x", "e"]
        var faces: [(String, (CGFloat) -> UIFont?)] = [("system", { .systemFont(ofSize: $0) })]
        for name in [".SFCompact-Regular", ".SFCompactText-Regular", ".SFCompactDisplay-Regular", ".SFUI-Regular", ".SFUIText-Regular", ".SFUIDisplay-Regular", ".SFCompact"] {
            faces.append((name, { UIFont(name: name, size: $0) }))
        }
        if let d = UIFont.systemFont(ofSize: 22).fontDescriptor.withDesign(.rounded) { faces.append(("rounded", { UIFont(descriptor: d, size: $0) })) }
        for (name, make) in faces {
            for size in [21.0, 21.5, 22.0, 24.0, 24.5, 25.0] as [CGFloat] {
                guard let f = make(size) else { print("PROBE \(name) missing"); break }
                let c = caps.map { l -> String in let (w, h) = Self.ink(l, font: f); return "\(l)\(w)x\(h)" }.joined(separator: " ")
                let l = lower.map { l -> String in let (w, h) = Self.ink(l, font: f); return "\(l)\(w)x\(h)" }.joined(separator: " ")
                print("PROBE \(name) [\(f.fontName)] \(size): \(c) | \(l)")
            }
        }
    }

    static func ink(_ s: String, font: UIFont) -> (Int, Int) {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 3; fmt.opaque = true; fmt.preferredRange = .standard
        let size = CGSize(width: 80, height: 60)
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            (s as NSString).draw(at: CGPoint(x: 10, y: 10), withAttributes: [.font: font, .foregroundColor: UIColor.black])
        }
        guard let cg = img.cgImage, let data = cg.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return (0, 0) }
        let bpr = cg.bytesPerRow, bpp = cg.bitsPerPixel / 8
        var x0 = Int.max, x1 = -1, y0 = Int.max, y1 = -1
        for y in 0..<cg.height { for x in 0..<cg.width {
            let i = y * bpr + x * bpp
            let l = (Int(p[i]) * 299 + Int(p[i+1]) * 587 + Int(p[i+2]) * 114) / 1000
            if l < 140 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) }
        }}
        return x1 < 0 ? (0, 0) : (x1 - x0 + 1, y1 - y0 + 1)
    }
}
