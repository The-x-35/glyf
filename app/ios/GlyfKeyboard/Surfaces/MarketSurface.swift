import UIKit

protocol MarketSurfaceDelegate: AnyObject {
    /// Buy, with the price the card shows: the pay panel (or Base's trade
    /// panel for a share Base has).
    func marketBuy(mint: String, symbol: String, price: String?)
    /// Sell: the pay panel buying USDC, paid in this token.
    func marketSell(mint: String, symbol: String)
    /// More crypto tools: turns the Crypto app on and opens it.
    func marketMoreCrypto()
}

/// A token's market card over the keys: "$bonk" or "$apple" on the strip, a
/// tap on Chart, and CoinGecko's price, a line for 1H / 24H / 7D / 30D (drag
/// along it to read a point), the market cap, volume and liquidity, the
/// worst safety flag, and Buy and Sell under it. Buy and Sell open the pay
/// panel; Phantom signs, as always. Twin of MarketPanelView.kt.
final class MarketSurface: UIView {

    weak var delegate: MarketSurfaceDelegate?

    static let ranges = MarketMath.ranges
    static let up = UIColor(red: 0x30 / 255, green: 0xC8 / 255, blue: 0x5E / 255, alpha: 1)
    static let down = UIColor(red: 1, green: 0x45 / 255, blue: 0x3A / 255, alpha: 1)

    let mint: String
    private(set) var symbol: String
    private var range = "1d"
    private var points: [Double] = []
    private var priceUSD: Double?
    private var shownPrice: String?
    private var loading = true
    private var failed = false
    private var lines: [String: [Double]] = [:]
    private var task: URLSessionDataTask?

    private let priceLabel = UILabel()
    private let nameLabel = UILabel()
    private let changePill = UILabel()
    private let chart = LineChartView()
    private var rangeButtons: [UIButton] = []
    private let creditLabel = UILabel()
    private let statsLabel = UILabel()
    private let flagLabel = UILabel()
    /// With the Crypto app switched off, the card offers it back (Arpit,
    /// 2026-12-13: "show user to enable more crypto features").
    private let moreButton = UIButton(type: .system)
    private let buyButton = UIButton(type: .system)
    private let sellButton = UIButton(type: .system)

    /// The strip's header while the card is up.
    var headerTitle: String { symbol }

    init(mint: String, symbol: String, price: String?) {
        self.mint = mint
        self.symbol = symbol.uppercased()
        self.shownPrice = price
        super.init(frame: .zero)
        backgroundColor = Glass.touchableGrid
        build()
        render()
        load()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { task?.cancel() }

    // MARK: build

    private func build() {
        priceLabel.font = .systemFont(ofSize: 26, weight: .bold)
        priceLabel.textColor = Glass.textPrimary
        priceLabel.text = shownPrice
        priceLabel.accessibilityIdentifier = "market:price"
        addSubview(priceLabel)

        nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
        nameLabel.textColor = Glass.textSecondary
        nameLabel.text = symbol
        addSubview(nameLabel)

        changePill.font = .systemFont(ofSize: 12, weight: .semibold)
        changePill.textAlignment = .center
        changePill.layer.cornerRadius = 11
        changePill.layer.cornerCurve = .continuous
        changePill.clipsToBounds = true
        changePill.accessibilityIdentifier = "market:change"
        addSubview(changePill)

        chart.accessibilityIdentifier = "market:chart"
        chart.onScrub = { [weak self] i in
            guard let self else { return }
            if let i, i < self.points.count { self.priceLabel.text = Smart.price(self.points[i]) } else { self.showPrice() }
        }
        addSubview(chart)

        for (id, title) in Self.ranges {
            let b = UIButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
            b.layer.cornerRadius = 13
            b.layer.cornerCurve = .continuous
            b.accessibilityIdentifier = "market:range:\(id)"
            b.addAction(UIAction { [weak self] _ in self?.pick(id) }, for: .touchUpInside)
            addSubview(b)
            rangeButtons.append(b)
        }

        // The credit CoinGecko asks for.
        creditLabel.text = "CoinGecko"
        creditLabel.font = .systemFont(ofSize: 10, weight: .medium)
        creditLabel.textColor = Glass.textSecondary
        addSubview(creditLabel)

        statsLabel.font = .systemFont(ofSize: 11, weight: .regular)
        statsLabel.textColor = Glass.textSecondary
        addSubview(statsLabel)

        flagLabel.font = .systemFont(ofSize: 11, weight: .medium)
        flagLabel.textColor = UIColor(red: 0xE8 / 255, green: 0xA3 / 255, blue: 0x3D / 255, alpha: 1)
        addSubview(flagLabel)

        for (b, title, color, id) in [(buyButton, "Buy", Self.up, "market:buy"), (sellButton, "Sell", Self.down, "market:sell")] {
            b.setTitle(title, for: .normal)
            b.setTitleColor(.white, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
            b.backgroundColor = color
            b.layer.cornerRadius = 12
            b.layer.cornerCurve = .continuous
            b.accessibilityIdentifier = id
            addSubview(b)
        }
        buyButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.delegate?.marketBuy(mint: self.mint, symbol: self.symbol,
                                     price: self.priceUSD.map { Smart.price($0) } ?? self.shownPrice)
        }, for: .touchUpInside)
        sellButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.delegate?.marketSell(mint: self.mint, symbol: self.symbol)
        }, for: .touchUpInside)

        moreButton.setTitle("More crypto tools", for: .normal)
        moreButton.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        moreButton.tintColor = Glass.accentPrimary
        moreButton.accessibilityIdentifier = "market:more"
        moreButton.isHidden = SettingsStore.current.cryptoApp != false
        moreButton.addAction(UIAction { [weak self] _ in self?.delegate?.marketMoreCrypto() }, for: .touchUpInside)
        addSubview(moreButton)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        let side: CGFloat = 14
        let pillW = max(70, changePill.intrinsicContentSize.width + 18)
        changePill.frame = CGRect(x: w - side - pillW, y: 14, width: pillW, height: 22)
        priceLabel.frame = CGRect(x: side, y: 6, width: changePill.frame.minX - side - 8, height: 32)
        nameLabel.frame = CGRect(x: side, y: 37, width: w - side * 2, height: 16)
        if !moreButton.isHidden {
            let mw = moreButton.intrinsicContentSize.width
            moreButton.frame = CGRect(x: w - side - mw, y: 36, width: mw, height: 18)
            nameLabel.frame.size.width = moreButton.frame.minX - side - 8
        }

        let buttonH: CGFloat = 42
        let buttonY = h - 10 - buttonH
        let half = (w - side * 2 - 10) / 2
        buyButton.frame = CGRect(x: side, y: buttonY, width: half, height: buttonH)
        sellButton.frame = CGRect(x: side + half + 10, y: buttonY, width: half, height: buttonH)

        var y = buttonY - 8
        if !(flagLabel.text ?? "").isEmpty {
            flagLabel.frame = CGRect(x: side, y: y - 15, width: w - side * 2, height: 15)
            y -= 16
        } else { flagLabel.frame = .zero }
        statsLabel.frame = CGRect(x: side, y: y - 15, width: w - side * 2, height: 15)
        y -= 19
        var x = side
        for b in rangeButtons {
            let bw = b.intrinsicContentSize.width + 16
            b.frame = CGRect(x: x, y: y - 26, width: bw, height: 26)
            x += bw + 4
        }
        creditLabel.sizeToFit()
        creditLabel.frame.origin = CGPoint(x: w - side - creditLabel.bounds.width, y: y - 26 + (26 - creditLabel.bounds.height) / 2)
        y -= 30
        let chartTop: CGFloat = 58
        chart.frame = CGRect(x: side - 4, y: chartTop, width: w - (side - 4) * 2, height: max(30, y - chartTop))
    }

    // MARK: data

    private func load() {
        task = BackendClient.shared.evmJSONResult(path: "/market/card?mint=\(Self.q(mint))&range=\(range)") { [weak self] ok, obj in
            guard let self else { return }
            self.loading = false
            guard ok, let token = obj?["token"] as? [String: Any] else {
                self.failed = self.points.isEmpty
                self.render()
                return
            }
            if let s = token["symbol"] as? String, !s.isEmpty { self.symbol = s.uppercased() }
            let name = token["name"] as? String ?? ""
            self.nameLabel.text = !name.isEmpty && name.lowercased() != self.symbol.lowercased() ? "\(name) · \(self.symbol)" : self.symbol
            self.priceUSD = MarketMath.number(token["priceUsd"])
            self.points = MarketMath.series(obj)
            self.lines[self.range] = self.points
            var stats: [String] = []
            if let v = MarketMath.number(token["marketCapUsd"]), v > 0 { stats.append("MCap $\(MarketMath.compact(v))") }
            if let v = MarketMath.number(token["volume24hUsd"]), v > 0 { stats.append("Vol 24h $\(MarketMath.compact(v))") }
            if let v = MarketMath.number(token["liquidityUsd"]), v > 0 { stats.append("Liq $\(MarketMath.compact(v))") }
            self.statsLabel.text = stats.joined(separator: " · ")
            let flag = ((token["safety"] as? [String: Any])?["flags"] as? [String])?.first
            self.flagLabel.text = flag.map { "⚠︎ \($0)" } ?? ""
            self.render()
        }
    }

    private func pick(_ id: String) {
        guard id != range else { return }
        range = id
        if let line = lines[id] { points = line; render(); return }
        loading = true
        render()
        task?.cancel()
        task = BackendClient.shared.evmJSONResult(path: "/market/chart?mint=\(Self.q(mint))&range=\(id)") { [weak self] ok, obj in
            guard let self, self.range == id else { return }
            self.loading = false
            let line = MarketMath.series(obj)
            if ok, !line.isEmpty { self.points = line; self.lines[id] = line }
            self.render()
        }
    }

    private static func q(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
    }

    // MARK: render

    private func showPrice() {
        if let p = priceUSD { priceLabel.text = Smart.price(p) } else { priceLabel.text = shownPrice }
    }

    private func render() {
        showPrice()
        let move = MarketMath.change(points)
        let up = (move ?? 0) >= 0
        let title = Self.ranges.first { $0.id == range }?.title ?? ""
        if let move {
            changePill.text = "\(MarketMath.pct(move)) · \(title)"
            changePill.backgroundColor = up ? Self.up : Self.down
            changePill.textColor = .white
        } else {
            changePill.text = failed ? "No chart" : "…"
            changePill.backgroundColor = Glass.surfaceCard
            changePill.textColor = Glass.textSecondary
        }
        chart.set(points, color: up ? Self.up : Self.down, loading: loading)
        for (i, b) in rangeButtons.enumerated() {
            let on = Self.ranges[i].id == range
            b.setTitleColor(on ? Glass.textPrimary : Glass.textSecondary, for: .normal)
            b.backgroundColor = on ? Glass.surfaceCard : .clear
        }
        setNeedsLayout()
    }
}

/// The price line: a stroke, a fill fading under it, a dot at the end, and a
/// finger dragged along it reads the price at that point.
final class LineChartView: UIView {
    var onScrub: ((Int?) -> Void)?
    private var points: [Double] = []
    private var color = MarketSurface.up
    private var loading = false
    private var scrub: Int?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ points: [Double], color: UIColor, loading: Bool) {
        self.points = points
        self.color = color
        self.loading = loading
        setNeedsDisplay()
    }

    private func point(_ i: Int, lo: Double, hi: Double) -> CGPoint {
        let pad: CGFloat = 4
        let w = bounds.width - pad * 2, h = bounds.height - pad * 2
        let x = pad + (points.count > 1 ? w * CGFloat(i) / CGFloat(points.count - 1) : w / 2)
        let span = hi > lo ? hi - lo : 1
        return CGPoint(x: x, y: pad + h - h * CGFloat((points[i] - lo) / span))
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        guard points.count > 1, let lo = points.min(), let hi = points.max() else {
            ctx.setStrokeColor(Glass.textSecondary.withAlphaComponent(0.25).cgColor)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: 0, y: bounds.midY))
            ctx.addLine(to: CGPoint(x: bounds.width, y: bounds.midY))
            ctx.strokePath()
            return
        }
        let line = UIBezierPath()
        for i in points.indices {
            let p = point(i, lo: lo, hi: hi)
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        // The fill under the line, fading down.
        let area = line.copy() as! UIBezierPath
        area.addLine(to: CGPoint(x: point(points.count - 1, lo: lo, hi: hi).x, y: bounds.height))
        area.addLine(to: CGPoint(x: point(0, lo: lo, hi: hi).x, y: bounds.height))
        area.close()
        ctx.saveGState()
        area.addClip()
        let colors = [color.withAlphaComponent(0.28).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: bounds.height), options: [])
        }
        ctx.restoreGState()
        color.withAlphaComponent(loading ? 0.45 : 1).setStroke()
        line.lineWidth = 2
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        line.stroke()
        let at = scrub ?? points.count - 1
        let p = point(at, lo: lo, hi: hi)
        if scrub != nil {
            ctx.setStrokeColor(Glass.textSecondary.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: p.x, y: 0))
            ctx.addLine(to: CGPoint(x: p.x, y: bounds.height))
            ctx.strokePath()
        }
        color.setFill()
        UIBezierPath(ovalIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)).fill()
    }

    private func track(_ touches: Set<UITouch>) {
        guard points.count > 1, let t = touches.first else { return }
        let f = min(1, max(0, (t.location(in: self).x - 4) / max(1, bounds.width - 8)))
        scrub = Int((f * CGFloat(points.count - 1)).rounded())
        onScrub?(scrub)
        setNeedsDisplay()
    }

    private func release() {
        scrub = nil
        onScrub?(nil)
        setNeedsDisplay()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release() }
}
