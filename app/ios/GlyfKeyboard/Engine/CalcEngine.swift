import Foundation

/// The Calculator app's arithmetic (Arpit, 2026-12-13: "add a app in glyf
/// for calculator too, scientific and simple calc with a toggle"). The rules
/// and cases are shared/calc/cases.json, which CalcEngine.kt runs too:
/// implicit multiplication (2π, 3(4+1)), ^ right-associative and tighter
/// than a leading minus, % as hundredths, ! of a whole number up to 170,
/// unclosed brackets closed at the end, e as Euler's number. Anything it
/// does not fully understand is nil (Error), never a guess.
enum CalcEngine {

    static func evaluate(_ expression: String, degrees: Bool = false) -> Double? {
        guard let tokens = tokenize(expression), !tokens.isEmpty else { return nil }
        var p = Parser(tokens: tokens, degrees: degrees)
        guard let v = p.expression(), p.atEnd else { return nil }
        return v.isFinite ? v : nil
    }

    /// The display's form: 10 significant digits; scientific from 1e10 up
    /// and below 1e-4 (2.5e10, 1.234e-5); no trailing zeros; never "-0".
    static func format(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        if abs(value) < 1e-12 { return "0" }
        let sci = String(format: "%.9e", value)            // d.ddddddddde±XX
        guard let eIndex = sci.firstIndex(of: "e"), let exp = Int(sci[sci.index(after: eIndex)...]) else { return nil }
        if exp >= 10 || exp < -4 {
            return trimmed(String(sci[..<eIndex])) + "e" + String(exp)
        }
        let decimals = max(0, 9 - exp)
        let fixed = trimmed(String(format: "%.\(decimals)f", value))
        return fixed == "-0" ? "0" : fixed
    }

    private static func trimmed(_ s: String) -> String {
        guard s.contains(".") else { return s }
        var t = s
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t
    }

    // MARK: Tokens

    enum Token: Equatable {
        case number(Double)
        case op(Character)        // + - * / ^ % ! ( ) √
        case function(String)     // sin cos tan asin acos atan ln log
        case constant(Double)     // π e
    }

    static let functions = ["asin", "acos", "atan", "sin", "cos", "tan", "ln", "log"]

    static func tokenize(_ text: String) -> [Token]? {
        let s = Array(text.replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: " ", with: ""))
        var out: [Token] = []
        var i = 0
        while i < s.count {
            let c = s[i]
            if c.isNumber || c == "." {
                var j = i
                while j < s.count, s[j].isNumber || s[j] == "." { j += 1 }
                guard let v = Double(String(s[i..<j])) else { return nil }
                out.append(.number(v)); i = j
            } else if "+-*/^%!()√".contains(c) {
                out.append(.op(c)); i += 1
            } else if c == "π" {
                out.append(.constant(Double.pi)); i += 1
            } else if c.isLetter {
                let rest = String(s[i...])
                if let f = functions.first(where: { rest.hasPrefix($0) }) {
                    out.append(.function(f)); i += f.count
                } else if c == "e" {
                    out.append(.constant(M_E)); i += 1
                } else {
                    return nil
                }
            } else {
                return nil
            }
        }
        return out
    }

    // MARK: Parser

    private struct Parser {
        let tokens: [Token]
        let degrees: Bool
        var i = 0

        init(tokens: [Token], degrees: Bool) {
            self.tokens = tokens
            self.degrees = degrees
        }

        var atEnd: Bool { i >= tokens.count }
        var peek: Token? { atEnd ? nil : tokens[i] }

        mutating func eat(_ c: Character) -> Bool {
            if peek == .op(c) { i += 1; return true }
            return false
        }

        /// Whether the next token can start a factor: 2π, 3(4+1), 2√9.
        var startsFactor: Bool {
            switch peek {
            case .number?, .constant?, .function?: return true
            case .op(let c)?: return c == "(" || c == "√"
            default: return false
            }
        }

        mutating func expression() -> Double? {
            guard var v = term() else { return nil }
            while true {
                if eat("+") { guard let r = term() else { return nil }; v += r }
                else if eat("-") { guard let r = term() else { return nil }; v -= r }
                else { return v }
            }
        }

        mutating func term() -> Double? {
            guard var v = unary() else { return nil }
            while true {
                if eat("*") { guard let r = unary() else { return nil }; v *= r }
                else if eat("/") { guard let r = unary() else { return nil }; v /= r }
                else if startsFactor { guard let r = unary() else { return nil }; v *= r }
                else { return v }
            }
        }

        mutating func unary() -> Double? {
            if eat("-") { return unary().map { -$0 } }
            if eat("+") { return unary() }
            return power()
        }

        mutating func power() -> Double? {
            guard let base = postfix() else { return nil }
            if eat("^") {
                guard let exponent = unary() else { return nil }
                return pow(base, exponent)
            }
            return base
        }

        mutating func postfix() -> Double? {
            guard var v = primary() else { return nil }
            while true {
                if eat("%") { v /= 100 }
                else if eat("!") {
                    guard v >= 0, v <= 170, v == v.rounded() else { return nil }
                    v = (1...max(1, Int(v))).reduce(1.0) { $0 * Double($1) }
                } else { return v }
            }
        }

        mutating func primary() -> Double? {
            guard let t = peek else { return nil }
            switch t {
            case .number(let v), .constant(let v):
                i += 1
                return v
            case .op("("):
                i += 1
                guard let v = expression() else { return nil }
                // A bracket left open is closed at the end.
                if !eat(")") && !atEnd { return nil }
                return v
            case .op("√"):
                i += 1
                guard let v = postfix() else { return nil }
                return v.squareRoot()
            case .function(let name):
                i += 1
                guard let x = postfix() else { return nil }
                return apply(name, x)
            default:
                return nil
            }
        }

        func apply(_ name: String, _ x: Double) -> Double? {
            let toRad = degrees ? Double.pi / 180 : 1
            let fromRad = degrees ? 180 / Double.pi : 1
            switch name {
            case "sin": return sin(x * toRad)
            case "cos": return cos(x * toRad)
            case "tan": return tan(x * toRad)
            case "asin": return asin(x) * fromRad
            case "acos": return acos(x) * fromRad
            case "atan": return atan(x) * fromRad
            case "ln": return log(x)
            case "log": return log10(x)
            default: return nil
            }
        }
    }
}
