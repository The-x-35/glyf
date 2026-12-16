import UIKit

/// The apps the keyboard searches in, drawn with their own marks (Arpit,
/// 16 Dec: "why don't you have the logos of YouTube, Google Search, Google
/// Maps correctly"). Paths are drawn in code: a keyboard extension keeps no
/// asset catalogue of other companies' icons, and code stays sharp at every size.
enum AppLogo: String, CaseIterable {
    case google, youtube, shorts, maps, contacts

    /// The mark alone, `size` points square, in its own colours.
    func image(size: CGFloat) -> UIImage? {
        switch self {
        case .google: return AppLogos.google(size: size)
        case .youtube: return AppLogos.youtube(size: size)
        case .shorts: return AppLogos.shorts(size: size)
        case .maps: return AppLogos.maps(size: size)
        case .contacts: return AppLogos.contacts(size: size)
        }
    }
}

enum AppLogos {

    // MARK: Google's G (the four-colour mark, on a 48-unit grid)

    static func google(size: CGFloat) -> UIImage? {
        draw(size: size, grid: 48) { ctx in
            let parts: [(UInt32, String)] = [
                (0xEA4335, "M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"),
                (0x4285F4, "M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"),
                (0xFBBC05, "M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"),
                (0x34A853, "M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"),
            ]
            for (hex, d) in parts {
                ctx.setFillColor(UIColor(hex: hex).cgColor)
                ctx.addPath(SVGPath.parse(d))
                ctx.fillPath()
            }
        }
    }

    // MARK: YouTube (red rounded play button)

    static func youtube(size: CGFloat) -> UIImage? {
        draw(size: size, grid: 48) { ctx in
            // The play button is 48 × 34, its corners about a fifth of its height.
            let box = CGRect(x: 0, y: 7, width: 48, height: 34)
            ctx.setFillColor(UIColor(hex: 0xFF0000).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: 9.5).cgPath)
            ctx.fillPath()
            ctx.setFillColor(UIColor.white.cgColor)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 19.2, y: 16.8))
            p.addLine(to: CGPoint(x: 19.2, y: 31.2))
            p.addLine(to: CGPoint(x: 31.7, y: 24))
            p.closeSubpath()
            ctx.addPath(p)
            ctx.fillPath()
        }
    }

    // MARK: Shorts (the red upright bolt with a play mark)

    static func shorts(size: CGFloat) -> UIImage? {
        draw(size: size, grid: 48) { ctx in
            // Two rounded bars stacked on a slant: Shorts' folded play shape.
            ctx.saveGState()
            ctx.translateBy(x: 24, y: 24)
            ctx.rotate(by: -0.42)
            ctx.translateBy(x: -24, y: -24)
            ctx.setFillColor(UIColor(hex: 0xFF0000).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: 11, y: 4, width: 26, height: 40),
                                     cornerRadius: 13).cgPath)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.setFillColor(UIColor.white.cgColor)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 20, y: 17))
            p.addLine(to: CGPoint(x: 20, y: 31))
            p.addLine(to: CGPoint(x: 31.5, y: 24))
            p.closeSubpath()
            ctx.addPath(p)
            ctx.fillPath()
        }
    }

    // MARK: Google Maps (the four-colour pin)

    static func maps(size: CGFloat) -> UIImage? {
        draw(size: size, grid: 48) { ctx in
            // The pin: a circle drawn down to a point.
            let pin = CGMutablePath()
            let c = CGPoint(x: 24, y: 17), r: CGFloat = 15
            pin.addArc(center: c, radius: r, startAngle: .pi * 0.80, endAngle: .pi * 0.20, clockwise: false)
            pin.addQuadCurve(to: CGPoint(x: 24, y: 46), control: CGPoint(x: 32, y: 34))
            pin.addQuadCurve(to: CGPoint(x: 24 - r * cos(.pi * 0.20), y: c.y + r * sin(.pi * 0.20)),
                             control: CGPoint(x: 16, y: 34))
            pin.closeSubpath()
            ctx.saveGState()
            ctx.addPath(pin)
            ctx.clip()
            // Bands running up to the right, as on the app's icon: green at
            // the tip, yellow, blue on the left, red at the top right.
            func band(_ hex: UInt32, _ pts: [CGPoint]) {
                ctx.setFillColor(UIColor(hex: hex).cgColor)
                let p = CGMutablePath()
                p.addLines(between: pts)
                p.closeSubpath()
                ctx.addPath(p)
                ctx.fillPath()
            }
            band(0x34A853, [CGPoint(x: -4, y: 50), CGPoint(x: 52, y: 50), CGPoint(x: 52, y: 30), CGPoint(x: -4, y: 40)])
            band(0xFBBC04, [CGPoint(x: -4, y: 40), CGPoint(x: 52, y: 30), CGPoint(x: 52, y: 18), CGPoint(x: -4, y: 30)])
            band(0x4285F4, [CGPoint(x: -4, y: 30), CGPoint(x: 26, y: 24), CGPoint(x: 18, y: -4), CGPoint(x: -4, y: -4)])
            band(0xEA4335, [CGPoint(x: 18, y: -4), CGPoint(x: 26, y: 24), CGPoint(x: 52, y: 18), CGPoint(x: 52, y: -4)])
            ctx.restoreGState()
            // The dot in the middle.
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 5.6, y: c.y - 5.6, width: 11.2, height: 11.2))
        }
    }

    // MARK: Contacts (grey head and shoulders)

    static func contacts(size: CGFloat) -> UIImage? {
        draw(size: size, grid: 48) { ctx in
            let circle = CGRect(x: 2, y: 2, width: 44, height: 44)
            ctx.saveGState()
            ctx.addEllipse(in: circle)
            ctx.clip()
            let colours = [UIColor(hex: 0xA7ADB8).cgColor, UIColor(hex: 0x858B96).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 24, y: 2), end: CGPoint(x: 24, y: 46), options: [])
            }
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: 16, y: 10, width: 16, height: 16))
            ctx.fillEllipse(in: CGRect(x: 8, y: 29, width: 32, height: 26))
            ctx.restoreGState()
        }
    }

    /// Draws on a `grid`-unit square scaled to `size` points.
    private static func draw(size: CGFloat, grid: CGFloat, _ body: (CGContext) -> Void) -> UIImage? {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        return renderer.image { context in
            let ctx = context.cgContext
            ctx.scaleBy(x: size / grid, y: size / grid)
            body(ctx)
        }.withRenderingMode(.alwaysOriginal)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
