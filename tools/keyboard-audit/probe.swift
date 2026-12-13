import Foundation
import CoreGraphics
import ImageIO
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil)!
let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
let x0 = Int(CommandLine.arguments[2])!, y0 = Int(CommandLine.arguments[3])!, dx = Int(CommandLine.arguments[4])!, dy = Int(CommandLine.arguments[5])!, n = Int(CommandLine.arguments[6])!
var s: [String] = []
for i in 0..<n { let x = x0 + i*dx, y = y0 + i*dy; let k = (y*cg.width+x)*4; s.append("\(px[k]),\(px[k+1]),\(px[k+2])") }
print(s.joined(separator: " "))
