import Foundation
import CoreGraphics
import ImageIO
// cornerdump shot.png boxes.txt N : key0's top-left NxN corner as 0xRRGGBB (Swift array rows),
// after checking every key's four corners (mirrored) match it in RGB.
let a = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
func v(_ x: Int, _ y: Int) -> UInt32 { let i = (y * cg.width + x) * 4; return UInt32(px[i]) << 16 | UInt32(px[i+1]) << 8 | UInt32(px[i+2]) }
let N = Int(a[3])!
let boxes: [(Int, Int, Int, Int)] = try! String(contentsOfFile: a[2], encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("key ") }.compactMap {
    let f = $0.split(separator: " ").map { Int($0.dropFirst()) ?? 0 }; return f[4] > 110 ? (f[1], f[2], f[3], f[4]) : nil }
func block(_ b: (Int, Int, Int, Int), _ c: Int) -> [UInt32] {
    var out: [UInt32] = []
    for j in 0..<N { for i in 0..<N {
        let x = (c == 1 || c == 3) ? b.0 + b.2 - 1 - i : b.0 + i
        let y = (c == 2 || c == 3) ? b.1 + b.3 - 1 - j : b.1 + j
        out.append(v(x, y)) } }
    return out
}
// Optional fourth argument "bottom": the bottom-left corner (mirrored to top-left
// orientation), checked against both bottom corners only.
// "bl" / "br": that one corner alone (still mirrored), checked on every key.
let bottom = a.count > 4 && a[4] == "bottom"
let one: Int? = a.count > 4 ? ["bl": 2, "br": 3][a[4]] : nil
let refKey = a.count > 5 ? Int(a[5])! : 0   // a key whose glyph stays clear of the corner
let ref = block(boxes[refKey], one ?? (bottom ? 2 : 0))
var bad = 0
for (k, b) in boxes.enumerated() { for c in (one.map { [$0] } ?? (bottom ? [2, 3] : [0, 1])) where block(b, c) != ref {
    bad += 1; if bad < 10 { FileHandle.standardError.write("key\(k) corner\(c) differs\n".data(using: .utf8)!) } } }
FileHandle.standardError.write("\(boxes.count) keys, \(bad) corners differ\n".data(using: .utf8)!)
for j in 0..<N { print("        " + ref[(j*N)..<(j*N+N)].map { String(format: "0x%06X", $0) }.joined(separator: ", ") + ",") }
