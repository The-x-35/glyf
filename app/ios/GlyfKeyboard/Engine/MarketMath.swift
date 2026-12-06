import Foundation

/// The market card's figures (MarketSurface), kept pure for RunnerTests.
/// Twin of MarketPanelView's companion on Android.
enum MarketMath {
    /// The server's four ranges and the chips' names for them.
    static let ranges: [(id: String, title: String)] = [("1h", "1H"), ("1d", "24H"), ("7d", "7D"), ("30d", "30D")]

    /// The move over a line, first point to last, in percent.
    static func change(_ points: [Double]) -> Double? {
        guard let first = points.first, let last = points.last, first > 0 else { return nil }
        return (last - first) / first * 100
    }

    /// "+4.21%", "-0.80%": a move as the pill shows it.
    static func pct(_ v: Double) -> String {
        (v >= 0 ? "+" : "") + String(format: abs(v) >= 10 ? "%.1f%%" : "%.2f%%", v)
    }

    /// "1.2B", "50M", "467K": a figure a line can hold.
    static func compact(_ v: Double) -> String {
        func short(_ x: Double, _ s: String) -> String {
            var t = x >= 100 ? String(format: "%.0f", x) : String(format: "%.1f", x)
            if t.hasSuffix(".0") { t.removeLast(2) }
            return t + s
        }
        if v >= 1e12 { return short(v / 1e12, "T") }
        if v >= 1e9 { return short(v / 1e9, "B") }
        if v >= 1e6 { return short(v / 1e6, "M") }
        if v >= 1e3 { return short(v / 1e3, "K") }
        return String(format: "%.0f", v)
    }

    /// The `points` of a /market answer, numbers or numeric strings.
    static func series(_ obj: [String: Any]?) -> [Double] {
        ((obj?["points"] as? [Any]) ?? []).compactMap(number)
    }

    static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }
}
