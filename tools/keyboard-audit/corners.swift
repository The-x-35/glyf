import Foundation
import CoreGraphics
import ImageIO
// corners shot.png boxes.txt N : extracts the four NxN corner blocks of every key (lum), checks symmetry and sameness
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil)!
let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
func v(_ x: Int, _ y: Int) -> Int { Int(px[(y * cg.width + x) * 4]) }   // red channel
let N = Int(CommandLine.arguments[3])!
let boxes: [(Int, Int, Int, Int)] = try! String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("key ") }.compactMap {
    let f = $0.split(separator: " ").map { Int($0.dropFirst()) ?? 0 }; return f[4] > 110 ? (f[1], f[2], f[3], f[4]) : nil }
// Corner block of key b, corner c (0 TL,1 TR,2 BL,3 BR), mirrored into TL orientation.
func block(_ b: (Int, Int, Int, Int), _ c: Int) -> [Int] {
    var out: [Int] = []
    for j in 0..<N { for i in 0..<N {
        let x = (c == 1 || c == 3) ? b.0 + b.2 - 1 - i : b.0 + i
        let y = (c == 2 || c == 3) ? b.1 + b.3 - 1 - j : b.1 + j
        out.append(v(x, y)) } }
    return out
}
let ref = block(boxes[0], 0)
var report: [String] = []
for (k, b) in boxes.enumerated() { for c in 0..<4 {
    let bl = block(b, c); let d = zip(bl, ref).map { abs($0 - $1) }; let n = d.filter { $0 > 0 }.count
    if n > 0 { report.append("key\(k) corner\(c): \(n) px differ, max \(d.max()!)") } } }
print(report.isEmpty ? "ALL corners identical to key0 TL (mirrored)" : report.prefix(20).joined(separator: "\n"))
print("TL block of key0 (\(N)x\(N)):")
for j in 0..<N { print(ref[(j*N)..<(j*N+N)].map { String(format: "%3d", $0) }.joined(separator: " ")) }
