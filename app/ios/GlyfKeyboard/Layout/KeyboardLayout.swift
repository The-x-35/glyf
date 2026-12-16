import UIKit

/// Key model + static layout tables (§6.1: QWERTY, letters/numbers/symbols,
/// long-press accents). Pure data — geometry happens in KeyboardView.
struct KeySpec: Equatable {
    enum Kind: Equatable {
        case char(String)          // taps insert; display follows shift
        case shift
        case delete
        case space
        case ret                   // never rebound (§1.4)
        case globe                 // never rebound (§1.4)
        case mode(String)          // "123" | "ABC" | "#+="
        case emoji
        case mic                   // Glyf's voice typing, where Apple has dictation
    }

    var kind: Kind
    /// Width in key columns (pitches), the unit the system keyboard is drawn
    /// on: one letter is 1, and every row adds up to 10. -1 = fill remaining
    /// (space bar). Measured against iOS: see KeyboardView.layoutSubviews.
    var units: CGFloat = 1
    /// shift, delete and the third row's mode key: they keep their column
    /// but are drawn at KeyMetrics.sideKeyWidth, which is what leaves the
    /// wider gap iOS draws between them and the letters.
    var sideKey: Bool = false
    /// Which side the air is on (delete keeps its right edge).
    var gapLeading: Bool = false
    var accents: [String] = []
    /// A digit-pad key: Apple's pad typography (22pt digits, their letters
    /// under them) and no press balloon.
    var pad: Bool = false
    /// The letters under a pad digit ("ABC").
    var subtitle: String? = nil
    /// Drawn without a key cap, like the function keys on Apple's pads.
    var bare: Bool = false
    /// Shown instead of what the key types ("pause" types a comma).
    var title: String? = nil
    /// Greyed and inert: the digits under the phone pad's symbols page, and
    /// the number pad's empty corner.
    var disabled: Bool = false
    /// The globe row's 123, globe, emoji, mic (`.small`) and return
    /// (`.ret`): a board may give them its own widths (the Duo's inner screen).
    enum BottomRole { case none, small, ret }
    var bottomRole: BottomRole = .none

    var isChar: Bool { if case .char = kind { return true }; return false }

    var char: String? { if case let .char(c) = kind { return c }; return nil }

    /// Stable id for bindings + tests: the lowercase char, or a symbol name.
    var id: String {
        switch kind {
        case .char(let c): return c
        case .shift: return "shift"
        case .delete: return "delete"
        case .space: return "space"
        case .ret: return "return"
        case .globe: return "globe"
        case .mode(let m): return "mode:\(m)"
        case .emoji: return "emojikey"
        case .mic: return "mic"
        }
    }
}

enum KeyboardMode { case letters, symbols1, symbols2 }

/// The letter layouts the app's Layout picker offers (Keyboard › Layout ›
/// Letters), the set iOS itself offers for English plus Colemak, which
/// Gboard and SwiftKey carry. Every one fits today's grid key for key: ten
/// keys on the top row, nine or ten on the middle one, seven between shift
/// and delete, so no key changes size. Dvorak is left out on purpose: its
/// bottom row has nine letters plus a semicolon, which only fits by making
/// the keys narrower, and that is a rule (never change key dimensions).
enum LetterLayout: String, CaseIterable {
    case qwerty, qwertz, azerty, colemak

    /// A saved id, or QWERTY for nil and for an id this build doesn't know.
    init(id: String?) { self = LetterLayout(rawValue: id ?? "") ?? .qwerty }

    /// The three letter rows, top first. Not only letters: AZERTY ends its
    /// bottom row with the apostrophe (as Apple's and Gboard's French
    /// AZERTY do), and Colemak's semicolon slot carries it too, being the
    /// punctuation English types most inside words.
    var rows: [String] {
        switch self {
        case .qwerty: return ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        case .qwertz: return ["qwertzuiop", "asdfghjkl", "yxcvbnm"]
        case .azerty: return ["azertyuiop", "qsdfghjklm", "wxcvbn'"]
        case .colemak: return ["qwfpgjluy'", "arstdhneio", "zxcvbkm"]
        }
    }
}

/// What the focused field asked for (§6.1 "behave like the system keyboard
/// everywhere"): plain text, the keys an email, web address, search or
/// Twitter field needs on the space row, WebKit's number fields, or a
/// digit pad for number/phone/decimal fields.
enum KeyboardContext { case text, email, url, webSearch, twitter, numbers,
                            numberPad, decimalPad, phonePad

    init(keyboardType: UIKeyboardType?) {
        switch keyboardType {
        case .emailAddress: self = .email
        case .URL: self = .url
        // Safari's address bar: it takes searches too, so it keeps a space bar.
        case .webSearch: self = .webSearch
        case .twitter: self = .twitter
        case .numbersAndPunctuation: self = .numbers
        case .numberPad, .asciiCapableNumberPad: self = .numberPad
        case .decimalPad: self = .decimalPad
        case .phonePad, .namePhonePad: self = .phonePad
        default: self = .text
        }
    }

    var isPad: Bool {
        self == .numberPad || self == .decimalPad || self == .phonePad
    }
}

enum KeyboardLayout {

    static let accents: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"],
        "e": ["è", "é", "ê", "ë", "ē", "ė", "ę"],
        "i": ["î", "ï", "í", "ī", "į", "ì"],
        "o": ["ô", "ö", "ò", "ó", "œ", "ø", "ō", "õ"],
        "u": ["û", "ü", "ù", "ú", "ū"],
        "c": ["ç", "ć", "č"],
        "n": ["ñ", "ń"],
        "s": ["ß", "ś", "š"],
        "y": ["ÿ"],
        "z": ["ž", "ź", "ż"],
        "l": ["ł"],
        "0": ["°"],
        "-": ["–", "—", "•"],
        "/": ["\\"],
        // $ is the key, like the system keyboard; the rest are under it.
        "$": ["₹", "€", "£", "¥", "₩"],
        "&": ["§"],
        "\"": ["„", "“", "”", "«", "»"],
        "'": ["‘", "’", "‚", "`"],
        "!": ["¡"],
        "?": ["¿"],
        ".": ["…"],
    ]

    /// The field type the bottom row is drawn for. With the @ and .com keys
    /// off (the iPhone default, Arpit 2026-12-13) email, web, search and
    /// twitter fields get a text field's row; pads stay pads.
    static func rowContext(_ context: KeyboardContext, contextKeys: Bool) -> KeyboardContext {
        if contextKeys || context.isPad { return context }
        switch context {
        case .email, .url, .webSearch, .twitter: return .text
        default: return context
        }
    }

    /// `letters` is the picked letter layout; `comma` and `period` put those
    /// keys either side of the space bar on the letters (Gboard's "Comma
    /// key" and "Period key"), each a bottom-row key wide, taken from the
    /// space bar. All three only ever change the letters page of a text
    /// field: the defaults are today's keyboard exactly.
    static func rows(mode: KeyboardMode, numberRow: Bool, globe: Bool,
                     context: KeyboardContext = .text, letters: LetterLayout = .qwerty,
                     comma: Bool = false, period: Bool = false) -> [[KeySpec]] {
        if context.isPad { return padRows(context: context, mode: mode) }
        var result: [[KeySpec]] = []
        switch mode {
        case .letters:
            if numberRow {
                result.append("1234567890".map { key(String($0)) })
            }
            let r = letters.rows
            result.append(r[0].map { key(String($0)) })
            result.append(r[1].map { key(String($0)) })
            result.append([side(.shift)]
                + r[2].map { key(String($0)) }
                + [side(.delete, leading: true)])
            result.append(bottomRow(modeLabel: "123", globe: globe, context: context,
                                    comma: comma, period: period))
        case .symbols1:
            result.append("1234567890".map { key(String($0)) })
            result.append(["-", "/", ":", ";", "(", ")", localCurrency, "&", "@", "\""].map { c -> KeySpec in
                // The currency key holds the others, whichever it is.
                guard c == localCurrency else { return key(c) }
                return KeySpec(kind: .char(c), accents: (["$"] + (accents["$"] ?? [])).filter { $0 != c })
            })
            // Apple metrics: the five keys STRETCH between mode and delete.
            result.append([side(.mode("#+="))]
                + [".", ",", "?", "!", "'"].map { wide(key($0)) }
                + [side(.delete, leading: true)])
            result.append(bottomRow(modeLabel: "ABC", globe: globe, context: context))
        case .symbols2:
            result.append(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="].map { key($0) })
            result.append((["_", "\\", "|", "~", "<", ">"] + otherCurrencies + ["•"]).map { key($0) })
            result.append([side(.mode("123"))]
                + [".", ",", "?", "!", "'"].map { wide(key($0)) }
                + [side(.delete, leading: true)])
            result.append(bottomRow(modeLabel: "ABC", globe: globe, context: context))
        }
        return result
    }

    private static func key(_ c: String) -> KeySpec {
        KeySpec(kind: .char(c), accents: accents[c] ?? [])
    }

    /// shift, delete and the mode key on the third row: one and a half
    /// columns each, drawn at 1.35 letters so the air beside them matches
    /// the system keyboard on every phone width.
    private static func side(_ kind: KeySpec.Kind, leading: Bool = false) -> KeySpec {
        KeySpec(kind: kind, units: 1.5, sideKey: true, gapLeading: leading)
    }

    private static func wide(_ spec: KeySpec) -> KeySpec {
        var s = spec
        s.units = 1.4 // (10 − two 1.5 specials) ÷ 5, Apple-style stretch
        return s
    }

    /// The phone's region, as Apple's keyboard reads it for its currency
    /// keys. Tests set it.
    static var region: String? = Locale.current.region?.identifier
    private static let euro: Set<String> = ["AT", "BE", "CY", "DE", "EE", "ES", "FI", "FR", "GR", "HR", "IE",
                                            "IT", "LT", "LU", "LV", "MT", "NL", "PT", "SI", "SK"]
    /// The 123 page's currency key: the region's own, as on Apple's
    /// keyboard (₹ in India, measured on the iOS 27.2 sim), else $.
    static var localCurrency: String {
        switch region ?? "" {
        case "IN": return "\u{20B9}"
        case "GB": return "\u{00A3}"
        case "JP", "CN": return "\u{00A5}"
        case "KR": return "\u{20A9}"
        case let r where euro.contains(r): return "\u{20AC}"
        default: return "$"
        }
    }
    /// The #+= page's three currencies: € £ ¥ beside a $ key; otherwise $
    /// first and two of the rest (India: $ £ €, as Apple's).
    static var otherCurrencies: [String] {
        let local = localCurrency
        if local == "$" { return ["\u{20AC}", "\u{00A3}", "\u{00A5}"] }
        return ["$"] + ["\u{00A3}", "\u{20AC}", "\u{00A5}"].filter { $0 != local }.prefix(2)
    }

    /// The long press on .com, like Apple's.
    static let domains = [".net", ".org", ".edu", ".io", ".co"]

    /// 10 columns again: 1.25 + 1.25 + space + 2.5 on iOS, and the globe
    /// takes a column of its own where the system still asks us to draw it.
    /// Each field type gets the row Apple's keyboard shows it, measured on
    /// the iOS 26.5 simulator (402pt) and on an iPhone 16 Pro:
    ///
    ///     text        123 · emoji · space · return
    ///     email       123 · emoji · space (2.5) · @ · . · return
    ///     web address 123 · emoji · . · / · .com (5 columns shared) · return
    ///     search bar  123 · emoji · space · . (1) · return (1.75)
    ///     twitter     123 · emoji · space · @ · # · return
    ///     numbers     ABC (2.5) · space · return, no emoji
    ///
    /// Safari's address bar is the search bar: it takes searches, so it keeps
    /// the space bar and has no slash.
    ///
    /// With the comma or period key on, a text field's row becomes
    /// 123 · emoji · , · space · . · return (Gboard's and Samsung's order).
    private static func bottomRow(modeLabel: String, globe: Bool,
                                  context: KeyboardContext = .text,
                                  comma: Bool = false, period: Bool = false) -> [KeySpec] {
        if context == .numbers {
            return [KeySpec(kind: .mode(modeLabel), units: 2.5),
                    KeySpec(kind: .space, units: -1),
                    KeySpec(kind: .ret, units: 2.5)]
        }
        // iOS 27, where the system draws no bar under the keys (the iPhone
        // Duo): 123 · globe · emoji a letter wide each, space, a mic and a
        // one-and-a-half return (27.2 sim, 2026-12-13). The mic is Glyf's
        // voice typing.
        if globe, KeyMetrics.rowsOnBottomEdge, context == .text, !comma, !period {
            func key(_ k: KeySpec.Kind, _ u: CGFloat, _ role: KeySpec.BottomRole) -> KeySpec {
                var s = KeySpec(kind: k, units: u); s.bottomRole = role; return s
            }
            return [key(.mode(modeLabel), 1, .small), key(.globe, 1, .small), key(.emoji, 1, .small),
                    KeySpec(kind: .space, units: -1), key(.mic, 1, .small), key(.ret, 1.5, .ret)]
        }
        var row: [KeySpec] = [KeySpec(kind: .mode(modeLabel), units: 1.25)]
        if globe { row.append(KeySpec(kind: .globe, units: 1.25)) }
        row.append(KeySpec(kind: .emoji, units: 1.25))
        let dot = KeySpec(kind: .char("."), units: 1.25, accents: accents["."] ?? [])
        switch context {
        case .email:
            row.append(KeySpec(kind: .space, units: -1))
            row.append(KeySpec(kind: .char("@"), units: 1.25))
            row.append(dot)
        case .url:
            // No space bar: a web address has no spaces. The three share
            // what is left.
            row.append(KeySpec(kind: .char("."), units: -1, accents: accents["."] ?? []))
            row.append(KeySpec(kind: .char("/"), units: -1, accents: accents["/"] ?? []))
            row.append(KeySpec(kind: .char(".com"), units: -1, accents: domains))
        case .webSearch:
            row.append(KeySpec(kind: .space, units: -1))
            var narrowDot = dot
            narrowDot.units = 1
            row.append(narrowDot)
            row.append(KeySpec(kind: .ret, units: 1.75))
            return row
        case .twitter:
            row.append(KeySpec(kind: .space, units: -1))
            row.append(KeySpec(kind: .char("@"), units: 1.25))
            row.append(KeySpec(kind: .char("#"), units: 1.25))
        default:
            if comma { row.append(KeySpec(kind: .char(","), units: 1.25)) }
            row.append(KeySpec(kind: .space, units: -1))
            if period { row.append(dot) }
        }
        row.append(KeySpec(kind: .ret, units: 2.5))
        return row
    }

    /// The letters under each digit, as on Apple's pads.
    static let padLetters = ["2": "ABC", "3": "DEF", "4": "GHI", "5": "JKL",
                             "6": "MNO", "7": "PQRS", "8": "TUV", "9": "WXYZ"]

    /// Apple's digit pad for number, phone and decimal fields: three wide
    /// keys a row, the corner and delete drawn bare. The number pad's corner
    /// is empty, the decimal pad's is the locale's separator, and the phone
    /// pad's opens a second page (pause, wait, *, #, +) over greyed digits.
    /// iOS itself puts its own keyboard on phone fields (and passwords), so
    /// the phone pad here is only a fallback, drawn like Apple's anyway.
    private static func padRows(context: KeyboardContext, mode: KeyboardMode) -> [[KeySpec]] {
        func digit(_ d: String, disabled: Bool = false) -> KeySpec {
            KeySpec(kind: .char(d), pad: true, subtitle: padLetters[d], disabled: disabled)
        }
        func symbol(_ c: String, title: String? = nil) -> KeySpec {
            KeySpec(kind: .char(c), pad: true, title: title)
        }
        let delete = KeySpec(kind: .delete, pad: true, bare: true)
        if context == .phonePad, mode != .letters {
            return [
                [digit("1", disabled: true), digit("2", disabled: true), digit("3", disabled: true)],
                [symbol(",", title: "pause"), digit("5", disabled: true), symbol(";", title: "wait")],
                [symbol("*"), digit("8", disabled: true), symbol("#")],
                [KeySpec(kind: .mode("123"), pad: true, bare: true), symbol("+"), delete],
            ]
        }
        let corner: KeySpec
        switch context {
        case .decimalPad:
            corner = KeySpec(kind: .char(Locale.current.decimalSeparator ?? "."), pad: true, bare: true)
        case .phonePad:
            corner = KeySpec(kind: .mode("+*#"), pad: true, bare: true)
        default:
            corner = KeySpec(kind: .char(""), pad: true, bare: true, disabled: true)
        }
        return [
            [digit("1"), digit("2"), digit("3")],
            [digit("4"), digit("5"), digit("6")],
            [digit("7"), digit("8"), digit("9")],
            [corner, digit("0"), delete],
        ]
    }

    /// Where every key goes, for KeyboardView and the touch tests alike.
    ///
    /// QWERTY: a 10-column grid with Apple's constant margins and gaps
    /// (KeyMetrics). Keys with `units < 0` share what the fixed keys leave.
    /// Pads: Apple's, measured on the iOS 26.5 simulator at 402pt: three
    /// keys across the full width (5.5pt margins, 6.5pt gaps, 126pt keys),
    /// 48pt tall on the row pitch the letters use.
    static func frames(rows: [[KeySpec]], size: CGSize, context: KeyboardContext,
                       leftInset: CGFloat = 0, rightInset: CGFloat = 0)
        -> (frames: [CGRect], pitch: CGFloat, unitWidth: CGFloat, rowHeight: CGFloat) {
        let pad = context.isPad
        // A board with its own gap (the Duo's inner screen) is centred.
        let board = pad || !KeyMetrics.rowsOnBottomEdge ? nil : KeyLetterFace.board(screenWidth: size.width)
        let ownGap = board?.hGap
        let hGap = pad ? 6.5 : ownGap ?? KeyMetrics.hGap
        let margin = pad ? 5.5 : board.flatMap { b in
            b.hGap.map { (size.width - leftInset - rightInset - (10 * b.keyWidth + 9 * $0)) / 2 }
        } ?? KeyMetrics.sideMargin
        func unitsIn(_ row: [KeySpec]) -> [CGFloat] {
            if let bu = board?.bottomUnits, bu.count == row.count, row.contains(where: { $0.bottomRole != .none }) {
                return bu
            }
            return row.map(\.units)
        }
        let left = margin + leftInset
        let availW = size.width - left - margin - rightInset
        let columns: CGFloat = pad ? 3 : 10
        let pitch = (availW + hGap) / columns
        let unitWidth = pitch - hGap
        // iOS 27 lifts its rows off the view's bottom on some phones.
        let lift = KeyMetrics.rowLift(width: size.width)
        // A board with its own row pitch keeps it, rows on the bottom edge,
        // whatever height iOS hands the view (the Duo opened gives more).
        let rowH = rows.isEmpty ? 0 : board?.rowPitch ?? (size.height - lift) / CGFloat(rows.count)
        let top = board?.rowPitch.map { size.height - lift - CGFloat(rows.count) * $0 } ?? 0
        // Short rows (an iPhone on its side) close the gap up, so the keys
        // stay a size a thumb can hit.
        let vGap = board?.rowGap ?? (rowH < 45 ? 8 : KeyMetrics.vGap)
        let keyH = pad ? min(rowH, KeyMetrics.rowPitch(width: size.width)) - 6 : rowH - vGap
        let gapV = rowH - keyH

        var out: [CGRect] = []
        for (r, row) in rows.enumerated() {
            let ru = unitsIn(row)
            let fixedUnits = ru.filter { $0 > 0 }.reduce(0, +)
            let flexCount = CGFloat(row.filter { $0.units < 0 }.count)
            let flexUnits = flexCount > 0 ? max(1, columns - fixedUnits) / flexCount : 0
            let rowUnits = flexCount > 0 ? columns : fixedUnits
            let rowWidth = rowUnits * pitch - hGap
            var x = left + (availW - rowWidth) / 2
            let y = top + CGFloat(r) * rowH + (!pad && KeyMetrics.rowsOnBottomEdge ? gapV : gapV / 2)
            for (k, spec) in row.enumerated() {
                let units = ru[k] < 0 ? flexUnits : ru[k]
                let block = units * pitch - hGap
                // shift / delete / mode sit at 1.35 letters, which leaves the
                // wider gap iOS draws beside them.
                let w = spec.sideKey ? KeyMetrics.sideKeyWidth(keyWidth: unitWidth) : block
                out.append(KeyMetrics.snapped(CGRect(x: spec.gapLeading ? x + block - w : x, y: y, width: w, height: keyH),
                                              pad: pad))
                x += units * pitch
            }
        }
        return (out, pitch, unitWidth, rowH)
    }
}

/// Which key a touch belongs to. Pure geometry over the laid-out key frames,
/// so it can be swept point by point in tests — KeyboardView owns the views,
/// this owns the rule.
///
/// The rule is Apple's: the key area has NO dead space. A finger that lands
/// in the gap between two keys, in the margin down the side, or a hair above
/// the top row still types the nearest key. Only a point more than half a key
/// away from everything is not a keystroke at all (the strip above).
enum KeyHit {

    /// Index into `frames` of the key a touch at `point` belongs to.
    ///
    /// `area` is the key region. Inside it there is NO cutoff: the middle row
    /// is indented, so the strip of screen beside A and beside L is further
    /// than half a key from anything, yet tapping there is unmistakably meant
    /// as A or L — Apple types them. A distance limit alone leaves those
    /// edges dead, which is exactly how they felt.
    static func index(at point: CGPoint, frames: [CGRect], pitch: CGFloat,
                      area: CGRect) -> Int? {
        // Directly under a key (with the small give Apple has) wins outright,
        // so a touch never jumps past the key it is visibly on.
        for (i, f) in frames.enumerated() where f.insetBy(dx: -3, dy: -5).contains(point) {
            return i
        }
        var best: Int?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (i, f) in frames.enumerated() {
            let dx = max(f.minX - point.x, 0, point.x - f.maxX)
            let dy = max(f.minY - point.y, 0, point.y - f.maxY)
            let d = dx * dx + dy * dy
            if d < bestDistance { bestDistance = d; best = i }
        }
        // Anywhere in the key region belongs to a key, however far it sits
        // from one. Beyond the region, half a key of overshoot and no more —
        // a tap on the strip above is not a keystroke.
        if area.contains(point) { return best }
        let reach = max(pitch, 1) / 2
        return bestDistance <= reach * reach ? best : nil
    }

    /// Where a touch may wander before it stops counting as `frame`'s key.
    ///
    /// Anchored to WHERE THE FINGER LANDED as well as to the key. A touch
    /// that came down in a gap was snapped to the NEAREST key, so it is
    /// legitimately outside that key's frame — measuring only from the frame
    /// threw the keystroke away on the first tremor, and a real finger always
    /// moves. That was accepted-then-dropped, and it got worse the faster you
    /// typed.
    static func slack(frame: CGRect, start: CGPoint,
                      dx: CGFloat, dy: CGFloat) -> CGRect {
        frame.insetBy(dx: -dx, dy: -dy)
            .union(CGRect(x: start.x - dx, y: start.y - dy,
                          width: dx * 2, height: dy * 2))
    }
}

/// Apple's invisible key targets (US 8,232,973, Kocienda et al.): the keys
/// look the same, but the letter likeliest to come next quietly owns more of
/// the glass around it, so "th" + a touch on the line between w and e types
/// e. Glyf's take is the "anchored" kind from Microsoft Research's study of
/// key-target resizing (Gunawardana, Paek, Meek 2010): every key keeps a
/// core that always types it, so an unlikely letter (a name, a new word) is
/// never out of reach and the board never feels like it is guessing.
///
/// Decided as a touch model times a language model. Where a finger lands is
/// a Gaussian around the key it meant (σ = 0.45 of a key pitch, per axis in
/// that axis's pitch); how likely each letter is comes from the typing
/// engine (TypingEngine.nextLetterOdds). The language model's pull is capped
/// so a border moves at most `maxShift` of a pitch toward the unlikely key,
/// and only toward a key the model actually prefers: with no preference the
/// board types exactly what plain geometry (KeyHit) says.
///
/// KeyTargets.kt is the Android twin; shared/typing/key-targets.json holds
/// cases both test suites run.
enum KeyTargets {
    /// Spread of touches around the key meant, in key pitches.
    static let sigma: Float = 0.45
    /// How far a border may move toward the less likely key, in key pitches
    /// (the key's core stops it at 0.25 from the centre).
    static let maxShift: Float = 0.26
    /// Half the core around a key's centre that always types that key.
    static let core: Float = 0.25
    /// The language model's weight on its log odds: a letter must be ~70x
    /// likelier than its neighbour to take the full shift.
    ///
    /// Tuned on KeyTargetsSimTests (2026-12-11): everyday messages typed with
    /// a finger scattering 0.28 of a key went from 10.3% of letters wrong to
    /// 3.6% (words wrong 33.6% → 10.9%); at 0.22 scatter 3.0% → 0.75%. The
    /// price is paid by words no dictionary knows (names, slang, codes):
    /// 2.0% → 4.4% of their letters at 0.22 scatter, the same at 0.28.
    /// Weight 0.5 helped messages less and hurt names more.
    static let weight: Float = 0.3
    /// Below this a letter counts as this likely (never seen next).
    static let floor: Float = 1e-4

    /// The key a touch types. `base` is plain geometry's answer (KeyHit);
    /// `centres` are the keys' centres, `letters` each key's lowercase letter
    /// (nil for space, shift and the rest, which never take part), in pixels
    /// with `pitch` across a row and `rowPitch` down.
    static func resolve(point: CGPoint, base: Int, centres: [CGPoint], letters: [UInt32?],
                        odds: [UInt32: Float]?, pitch: CGFloat, rowPitch: CGFloat,
                        maxShift: Float = KeyTargets.maxShift, weight: Float = KeyTargets.weight) -> Int {
        guard let odds, pitch > 0, rowPitch > 0, base < centres.count,
              let baseLetter = letters[base] else { return base }
        let px = Float(point.x / pitch), py = Float(point.y / rowPitch)
        func offset(_ i: Int) -> (Float, Float) {
            (px - Float(centres[i].x / pitch), py - Float(centres[i].y / rowPitch))
        }
        // The anchor: the middle of a key is always that key.
        let (bx, by) = offset(base)
        if abs(bx) <= core && abs(by) <= core { return base }

        let cap = maxShift / (sigma * sigma)
        func prior(_ letter: UInt32) -> Float {
            weight * log(max(odds[letter] ?? 0, floor))
        }
        let basePrior = prior(baseLetter)
        func score(_ i: Int, _ p: Float) -> Float {
            let (dx, dy) = offset(i)
            return -(dx * dx + dy * dy) / (2 * sigma * sigma) + p
        }
        let baseScore = score(base, basePrior)
        var best = base, bestScore = baseScore
        for (i, letter) in letters.enumerated() where i != base {
            guard let letter else { continue }
            let (dx, dy) = offset(i)
            guard dx * dx + dy * dy < 2.25 else { continue } // neighbours only
            // Only a letter the model prefers may take the touch, and by no
            // more than the cap.
            let lift = prior(letter) - basePrior
            guard lift > 0 else { continue }
            let s = score(i, basePrior + min(lift, cap))
            if s > bestScore { best = i; bestScore = s }
        }
        return best
    }
}

/// How a key's legend is drawn where it differs from what it types:
/// measured on Apple's keyboard (iOS 26.5 sim, 2026-11-04).
enum KeyLegend {
    /// Whether a press shows the balloon: single characters, not on a pad,
    /// never a key with a glyf bound to it (its press is the hold ring).
    static func showsBalloon(spec: KeySpec, isBound: Bool) -> Bool {
        spec.isChar && !spec.pad && (spec.char?.count ?? 0) == 1 && !isBound
    }

    /// Letters change with shift; digits and symbols don't.
    static func hasCase(_ c: String?) -> Bool {
        guard let c else { return false }
        return c.lowercased() != c.uppercased()
    }
    /// Apple's labels for the straight quotes: curly, as its keys show them
    /// (what is typed is unchanged).
    static let shownAs: [String: String] = ["\"": "\u{201D}", "'": "\u{2019}"]
    /// Symbols Apple draws bigger than its 22pt, by ink on the iOS 26.5 sim:
    /// * 9.7 x 10.3pt, • 7 x 7.3, # 15 x 18, . and , a little heavier.
    static let symbolScale: [String: CGFloat] = [
        "*": 1.48, "\u{2022}": 1.57, "#": 1.11, ".": 1.16, ",": 1.16,
    ]
    /// Grown that much, * rides high and • low in a centred label; Apple's
    /// sit 15pt and 16.7pt under the key's top.
    static let symbolOffset: [String: CGFloat] = ["*": 4, "\u{2022}": -3]
}

/// Which tracked touches iOS no longer reports: their keys are let go, so
/// a dropped touch never leaves a key lit (2026-12-14).
enum TouchBook {
    static func lost<K: Hashable, S: Sequence>(tracked: S, alive: Set<K>) -> [K] where S.Element == K {
        tracked.filter { !alive.contains($0) }
    }
}

/// A caret move in the host field while Search is open: the person tapped
/// the chat's text box (leave Search for the letters), unless the keyboard
/// itself just wrote there (a pasted result moves the caret too).
enum HostTap {
    static let ownWriteWindow: Double = 0.5

    static func leavesSearch(sinceOwnWrite seconds: Double) -> Bool { seconds > ownWriteWindow }
}

/// Return and backspace in Search (pure, tested).
enum SearchKeys {
    static func returnCloses(query: String, lastSubmitted: String?) -> Bool {
        query.isEmpty || query == lastSubmitted
    }
}
