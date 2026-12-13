import Foundation
import CoreGraphics
import ImageIO
// inkbox shot.png x y w h thr : bounding box of pixels with luminance below thr (or above, if thr<0 → |thr| bright ink)
let a = CommandLine.arguments
let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!; let cg = CGImageSourceCreateImageAtIndex(s, 0, nil)!
var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
let c = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
let x0 = Int(a[2])!, y0 = Int(a[3])!, w = Int(a[4])!, h = Int(a[5])!, t = Int(a[6])!
var bx0 = Int.max, by0 = Int.max, bx1 = -1, by1 = -1, n = 0
for y in y0..<(y0+h) { for x in x0..<(x0+w) {
    let i = (y * cg.width + x) * 4; let l = (Int(px[i]) * 299 + Int(px[i+1]) * 587 + Int(px[i+2]) * 114) / 1000
    if t > 0 ? l < t : l > -t { bx0 = min(bx0, x); bx1 = max(bx1, x); by0 = min(by0, y); by1 = max(by1, y); n += 1 } } }
print("ink x\(bx0)-\(bx1) y\(by0)-\(by1) (\(bx1-bx0+1)x\(by1-by0+1)) n\(n)")
