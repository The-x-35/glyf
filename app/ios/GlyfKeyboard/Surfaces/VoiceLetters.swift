import UIKit

/// The listening panel's river of characters (Arpit, 16 Dec 2026: design E,
/// "River with sparks"). Three currents of letters, numbers and symbols,
/// jumbled into one band, swell with the voice; loose characters drift up
/// out of it while someone talks; and the real letters of each word that is
/// heard rise out of the river to where they sit in the sentence, leaving a
/// short trail of characters behind like smoke. Drawn in the text colour on
/// the panel's clear glass, so it reads on any app's light or dark.
final class VoiceLetters: UIView {
    /// Loudness, 0–1, as it comes in.
    var level: Float = 0
    /// Not listening (finishing, polishing, a notice): the river settles.
    var calm = false
    /// Where the river runs, in this view's coordinates.
    var band: CGRect = .zero { didSet { if band.width != oldValue.width { seed() } } }
    var ink: UIColor = .label { didSet { attrCache.removeAll() } }
    /// These letters (UTF-16 offsets) have reached their places: the text
    /// shows each one now. Each lands on its own; none waits for another.
    var onLanded: (([Int]) -> Void)?

    static let anyGlyph = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789#@$%&*+=?!/<>")
    /// Characters by how much ink they carry, light to heavy.
    static let ramp = Array(".,:;'`-~^\"irctvxzsunaoe+=*?!/<>1234567890ABCDEFGHJKLNPQRSTUVXYZbdfghkmpqwy%&$#@M8WB")

    private struct Glyph { var x: CGFloat; let yo: CGFloat; let lane: Int; var ch: Character; let size: CGFloat }
    private struct Spark { var x, y: CGFloat; let vx, vy: CGFloat; var age: CGFloat; let life: CGFloat; let ch: Character }
    private struct Rise {
        let key: Int; let ch: String; let x0: CGFloat; var x1, y1: CGFloat
        /// Where it is heading right now: eases toward (x1, y1) when the text moves.
        var tx, ty: CGFloat
        let start, dur: CFTimeInterval
        let bend: CGFloat; let size: CGFloat; var y0: CGFloat?; var trailAt: CFTimeInterval
    }
    private struct Smoke { var x, y, age: CGFloat; let life: CGFloat; let ch: Character }

    private var cloud: [Glyph] = []
    private var sparks: [Spark] = []
    private var rises: [Rise] = []
    /// The next letter leaves no earlier than this, so letters keep their order.
    private var nextStart: CFTimeInterval = 0
    private var smoke: [Smoke] = []
    private var lvl: CGFloat = 0.06
    private var clock: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private var link: CADisplayLink?
    private var attrCache: [String: [NSAttributedString.Key: Any]] = [:]
    private var reduced: Bool { UIAccessibility.isReduceMotionEnabled }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    private func seed() {
        guard band.width > 0 else { cloud = []; return }
        cloud = (0..<210).map { _ in
            let yo = (CGFloat.random(in: 0...1) + .random(in: 0...1) + .random(in: 0...1) - 1.5) / 1.5
            return Glyph(x: .random(in: -10...(band.width + 10)), yo: yo, lane: Int.random(in: 0...2),
                         ch: Self.anyGlyph.randomElement()!, size: .random(in: 10...14))
        }
    }

    // MARK: Rising letters

    /// The real letters of new words: each with its UTF-16 offset in the
    /// text (key), and where it is drawn once landed (top-left, this view).
    func rise(_ letters: [(key: Int, ch: String, at: CGPoint)], size: CGFloat) {
        guard !letters.isEmpty, band.width > 0 else { return }
        // In reading order, each straight up from under its own place and
        // all at one quick pace, so a word reads as it arrives (Arpit, 16 Dec:
        // "letters should not be scrambled ... sent in the order they are").
        var at = max(clock, nextStart)
        for l in letters.sorted(by: { $0.key < $1.key }) {
            let x0 = min(band.maxX - 12, max(band.minX + 12, l.at.x))
            rises.append(Rise(key: l.key, ch: l.ch, x0: x0, x1: l.at.x, y1: l.at.y, tx: l.at.x, ty: l.at.y,
                              start: at, dur: 0.42, bend: 0, size: size, y0: nil, trailAt: 0))
            at += 0.022
        }
        nextStart = at
        rises.sort { $0.key < $1.key }
        running(window != nil)
    }

    /// The text moved (it scrolled up, or the words re-wrapped): letters in
    /// flight head for their new places.
    func retarget(_ places: [Int: CGPoint]) {
        for i in rises.indices { if let p = places[rises[i].key] { rises[i].x1 = p.x; rises[i].y1 = p.y } }
    }

    /// The recognizer rewrote these letters: they stop flying (the text
    /// shows the new ones in place).
    func drop(_ keys: Set<Int>) { if !keys.isEmpty { rises.removeAll { keys.contains($0.key) } } }

    /// Letters still in the air.
    var flying: Set<Int> { Set(rises.map(\.key)) }

    func clearRises() { rises.removeAll() }

    // MARK: Running

    override func didMoveToWindow() {
        super.didMoveToWindow()
        running(window != nil)
    }

    private func running(_ on: Bool) {
        if on {
            guard link == nil else { return }
            let l = CADisplayLink(target: Proxy(self), selector: #selector(Proxy.tick(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            link = l
            lastTick = 0
        } else {
            link?.invalidate()
            link = nil
        }
    }

    deinit { link?.invalidate() }

    /// CADisplayLink holds its target strongly.
    private final class Proxy {
        weak var owner: VoiceLetters?
        init(_ o: VoiceLetters) { owner = o }
        @objc func tick(_ l: CADisplayLink) { owner?.tick(l) }
    }

    private func tick(_ l: CADisplayLink) {
        let dt = lastTick == 0 ? 1.0 / 60 : min(0.05, l.timestamp - lastTick)
        lastTick = l.timestamp
        clock += dt
        let target = calm ? 0.06 : max(0.06, CGFloat(level))
        lvl += (target - lvl) * min(1, CGFloat(dt) * 9)
        step(CGFloat(dt))
        setNeedsDisplay()
    }

    private func env(_ x: CGFloat) -> CGFloat {
        guard band.width > 0 else { return 0 }
        return sin(.pi * min(1, max(0, (x - band.minX) / band.width)))
    }

    /// The river's centre line for a current, at x. Its swing and thickness
    /// scale with the band so every character stays inside it.
    private func centre(_ x: CGFloat, lane: Int) -> CGFloat {
        let sp: [CGFloat] = [1.9, 2.6, 3.4], ph: [CGFloat] = [0, 1.7, 3.1]
        let k = max(0.5, band.height / 88)
        return band.midY + sin(x * 0.034 - CGFloat(clock) * sp[lane] + ph[lane]) * (3 + 17 * lvl) * k * env(x)
    }

    private func step(_ dt: CGFloat) {
        let w = band.width
        if !reduced {
            for i in cloud.indices {
                let speed: [CGFloat] = [22, 38, 56]
                cloud[i].x -= (speed[cloud[i].lane] + 34 * lvl) * dt
                if cloud[i].x < band.minX - 12 { cloud[i].x += w + 24; cloud[i].ch = Self.anyGlyph.randomElement()! }
                if Double.random(in: 0...1) < 0.03 {
                    let core = 1 - min(1, abs(cloud[i].yo))
                    cloud[i].ch = Self.fromRamp(core * 0.9 + .random(in: 0...0.1))
                }
            }
            if !calm, w > 48, CGFloat.random(in: 0...1) < 0.55 * lvl + 0.1 {
                let x = CGFloat.random(in: (band.minX + 20)...(band.maxX - 20))
                sparks.append(Spark(x: x, y: centre(x, lane: 1) - 6, vx: .random(in: -6...6), vy: .random(in: -34 ... -18),
                                    age: 0, life: .random(in: 0.6...1.1), ch: Self.anyGlyph.randomElement()!))
            }
        }
        // Letters whose place moved (the text slid up) glide there over the
        // same 0.3 s the text takes, rather than jumping.
        let follow = min(1, dt * 12)
        for i in rises.indices {
            rises[i].tx += (rises[i].x1 - rises[i].tx) * follow
            rises[i].ty += (rises[i].y1 - rises[i].ty) * follow
        }
        for i in sparks.indices { sparks[i].age += dt; sparks[i].x += sparks[i].vx * dt; sparks[i].y += sparks[i].vy * dt }
        sparks.removeAll { $0.age >= $0.life }
        for i in smoke.indices { smoke[i].age += dt; smoke[i].y += 14 * dt }
        smoke.removeAll { $0.age >= $0.life }

        for i in rises.indices {
            let r = rises[i]
            guard clock >= r.start else { continue }
            if rises[i].y0 == nil {
                let k = max(0.5, band.height / 88)
                rises[i].y0 = centre(r.x0, lane: 1) - (4 + 10 * lvl) * k - r.size
            }
            let q = min(1, (clock - r.start) / r.dur)
            if q < 1 {
                if clock >= r.trailAt, !reduced {
                    let p = position(rises[i], q: CGFloat(q))
                    smoke.append(Smoke(x: p.x + .random(in: -3...3), y: p.y + r.size * 0.8 + .random(in: 2...8),
                                       age: 0, life: 0.45, ch: Self.anyGlyph.randomElement()!))
                    rises[i].trailAt = clock + 0.035
                }
            }
        }
        // Hand each landed letter to the text as it arrives.
        let landed = rises.filter { clock >= $0.start + $0.dur }.map(\.key)
        if !landed.isEmpty {
            let set = Set(landed)
            rises.removeAll { set.contains($0.key) }
            onLanded?(landed)
        }
    }

    private func position(_ r: Rise, q: CGFloat) -> CGPoint {
        let e = 1 - pow(1 - q, 3)
        let y0 = r.y0 ?? r.ty
        return CGPoint(x: r.x0 + (r.tx - r.x0) * e + sin(e * .pi) * r.bend, y: y0 + (r.ty - y0) * e)
    }

    static func fromRamp(_ w: CGFloat) -> Character {
        let n = ramp.count
        let i = Int((w * CGFloat(n - 1)).rounded()) + Int.random(in: -6...6)
        return ramp[max(0, min(n - 1, i))]
    }

    // MARK: Drawing

    private func attrs(size: CGFloat, heavy: Bool, alpha: CGFloat, mono: Bool = true) -> [NSAttributedString.Key: Any] {
        let a = (max(0, min(1, alpha)) * 20).rounded() / 20
        let key = "\(Int(size * 2))-\(heavy)-\(a)-\(mono)"
        if let hit = attrCache[key] { return hit }
        let font = mono ? UIFont.monospacedSystemFont(ofSize: size, weight: heavy ? .bold : .medium)
                        : UIFont.systemFont(ofSize: size, weight: .medium)
        let v: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink.withAlphaComponent(a)]
        attrCache[key] = v
        return v
    }

    override func draw(_ rect: CGRect) {
        guard band.width > 0 else { return }
        let k = max(0.5, band.height / 88)
        for g in cloud {
            let thick = (7 + 18 * lvl) * k
            let y = centre(g.x, lane: g.lane) + g.yo * thick * env(g.x) + CGFloat(g.lane - 1) * 5 * lvl * k
            let core = 1 - min(1, abs(g.yo))
            let a = (0.08 + 0.62 * lvl) * (0.35 + 0.65 * core) * pow(env(g.x), 0.7)
            guard a > 0.02 else { continue }
            (String(g.ch) as NSString).draw(at: CGPoint(x: g.x - g.size * 0.3, y: y - g.size * 0.6),
                                            withAttributes: attrs(size: g.size, heavy: core > 0.6, alpha: a))
        }
        for s in sparks {
            (String(s.ch) as NSString).draw(at: CGPoint(x: s.x, y: s.y),
                                            withAttributes: attrs(size: 10, heavy: false, alpha: 0.45 * (1 - s.age / s.life)))
        }
        for s in smoke {
            (String(s.ch) as NSString).draw(at: CGPoint(x: s.x, y: s.y),
                                            withAttributes: attrs(size: 10, heavy: false, alpha: 0.4 * (1 - s.age / s.life)))
        }
        for r in rises where clock >= r.start {
            let q = CGFloat(min(1, (clock - r.start) / r.dur)), e = 1 - pow(1 - q, 3)
            let p = position(r, q: q)
            let size = 13 + (r.size - 13) * e
            (r.ch as NSString).draw(at: CGPoint(x: p.x, y: p.y + (r.size - size)),
                                    withAttributes: attrs(size: size, heavy: false, alpha: 0.55 + 0.45 * e, mono: false))
        }
    }
}
