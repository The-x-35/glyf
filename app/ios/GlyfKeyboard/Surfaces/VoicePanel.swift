import UIKit

/// Voice typing, the whole keyboard (docs/APPS.md 5.17). While the app
/// listens, the strip and the keys give way to one frosted panel of exactly
/// the keyboard's size: ✕ throws the words away, the style pill picks how
/// they will read, ✓ types them in. The words come in big as they are heard,
/// with their punctuation, over a ribbon that moves with the voice. Nothing
/// else to press: there is no separate Transcribe step.
final class VoicePanel: UIView {

    enum Mode: Equatable {
        /// The mic opened the app; nothing heard here yet.
        case opening
        case listening(String)
        /// ✓ tapped: the recognizer is finishing the last words.
        case finishing(String)
        /// The style's glyf is rewriting the words before they go in.
        case polishing(String)
        /// One short line (no Full Access, the microphone busy…); ✕ closes.
        case notice(String)
    }

    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    var onStyle: ((VoiceLink.Style) -> Void)?
    /// The language button stepped to another language ("hi-IN").
    var onLanguage: ((String) -> Void)?
    /// The language heard, on the button beside ✕ ("EN", "HI").
    var language: String = VoiceLanguage.current { didSet { updateLanguage() } }
    private let languageButton = UIButton(type: .custom)

    private(set) var mode: Mode = .opening
    var style: VoiceLink.Style = .standard { didSet { updatePill() } }

    /// The panel is on screen and wanted (false while it fades away).
    private(set) var isUp = false

    private let material = UIVisualEffectView(effect: nil)
    private let contents = UIView()
    private let wash = CAGradientLayer()
    private let floorWash = CAGradientLayer()
    private let edge = CALayer()
    private let closeButton = UIButton(type: .custom)
    private let pill = UIButton(type: .custom)
    private let pillLabel = UILabel()
    private let pillChevron = UIImageView()
    private let doneButton = UIButton(type: .custom)
    private let textClip = UIView()
    private let textFade = CAGradientLayer()
    private let textLabel = UILabel()
    /// The river of characters the spoken letters rise out of (design E).
    private let ribbon = VoiceLetters()
    private let status = UILabel()
    private var menu: StyleMenu?
    private var shimmer: CAGradientLayer?

    /// The words on screen, and when the newest of them arrived.
    private var shownText = ""
    private var freshFrom = 0
    /// UTF-16 offsets: shown in the text up to here, sent rising up to here.
    /// Letters still rising (UTF-16 offset → length): clear in the text
    /// until each lands.
    private var rising: [Int: Int] = [:]
    private var settleWork: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        // Never fully clear: a keyboard drops touches on clear pixels.
        backgroundColor = Glass.touchableGrid
        accessibilityIdentifier = "voice:panel"
        clipsToBounds = true

        addSubview(material)
        contents.alpha = 0
        addSubview(contents)
        contents.layer.addSublayer(wash)
        contents.layer.addSublayer(floorWash)
        contents.layer.addSublayer(edge)
        wash.type = .radial
        wash.startPoint = CGPoint(x: 0.5, y: 0)
        wash.endPoint = CGPoint(x: 1.05, y: 1.1)
        floorWash.startPoint = CGPoint(x: 0.5, y: 1)
        floorWash.endPoint = CGPoint(x: 0.5, y: 0.35)

        closeButton.setImage(UIImage(systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
        closeButton.accessibilityIdentifier = "voice:cancel"
        closeButton.accessibilityLabel = "Cancel"
        closeButton.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        doneButton.setImage(UIImage(systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .bold)), for: .normal)
        doneButton.accessibilityIdentifier = "voice:done"
        doneButton.accessibilityLabel = "Done"
        doneButton.addAction(UIAction { [weak self] _ in self?.onDone?() }, for: .touchUpInside)
        for b in [closeButton, doneButton] {
            b.layer.cornerCurve = .continuous
            addPress(b)
        }

        pillLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        pillLabel.isUserInteractionEnabled = false
        pillChevron.image = UIImage(systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        pillChevron.contentMode = .center
        pillChevron.isUserInteractionEnabled = false
        pill.addSubview(pillLabel)
        pill.addSubview(pillChevron)
        pill.layer.cornerCurve = .continuous
        pill.accessibilityIdentifier = "voice:style"
        pill.addAction(UIAction { [weak self] _ in self?.toggleMenu() }, for: .touchUpInside)
        addPress(pill)

        textClip.clipsToBounds = true
        textClip.isUserInteractionEnabled = false
        textClip.layer.mask = textFade
        textFade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        textFade.locations = [0, 0.34, 1]
        textLabel.numberOfLines = 0
        textLabel.accessibilityIdentifier = "voice:text"
        textClip.addSubview(textLabel)

        status.font = .systemFont(ofSize: 15, weight: .medium)
        status.textAlignment = .center
        status.accessibilityIdentifier = "voice:status"
        status.isUserInteractionEnabled = false

        languageButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        languageButton.layer.cornerCurve = .continuous
        languageButton.accessibilityIdentifier = "voice:language"
        languageButton.addAction(UIAction { [weak self] _ in self?.nextLanguage() }, for: .touchUpInside)
        addPress(languageButton)
        updateLanguage()

        for v in [textClip, ribbon, status, closeButton, languageButton, pill, doneButton] as [UIView] {
            contents.addSubview(v)
        }
        ribbon.onLanded = { [weak self] keys in
            guard let self else { return }
            var changed = false
            for k in keys where self.rising.removeValue(forKey: k) != nil { changed = true }
            if changed { self.renderText(animatedFresh: false) }
        }
        applyPalette()
        show(.opening)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Look

    /// The theme's accent where it has one, else Glyf's violet.
    private var accent: UIColor {
        Glass.skin != nil ? Glass.chipAccent : Glass.accentPrimary
    }

    private var ribbonColors: [UIColor] {
        if Glass.skin != nil {
            let a = Glass.chipAccent
            return [a.mixed(with: .white, 0.35), a, a.mixed(with: UIColor(red: 0.3, green: 0.5, blue: 1, alpha: 1), 0.4)]
        }
        return Glass.chromeDark
            ? [UIColor(red: 0.80, green: 0.73, blue: 1, alpha: 1),
               UIColor(red: 0.58, green: 0.45, blue: 1, alpha: 1),
               UIColor(red: 0.40, green: 0.60, blue: 1, alpha: 1)]
            : [UIColor(red: 0.66, green: 0.55, blue: 1, alpha: 1),
               UIColor(red: 0.49, green: 0.36, blue: 1, alpha: 1),
               UIColor(red: 0.30, green: 0.50, blue: 1, alpha: 1)]
    }

    /// Colours follow the keyboard's light or dark (the host's) and theme.
    func applyPalette() {
        let dark = Glass.chromeDark
        if isUp {
            material.effect = Glass.reduceTransparency ? nil : Self.blur(dark: dark)
        }
        material.backgroundColor = Glass.reduceTransparency
            ? Glass.sheetPaint(dark: dark) : .clear
        let a = accent
        // Clear glass, no tint (Arpit, 16 Dec: "remove the purple tint").
        wash.colors = nil
        floorWash.colors = nil
        edge.backgroundColor = (dark ? UIColor.white.withAlphaComponent(0.10)
                                     : UIColor.white.withAlphaComponent(0.7)).cgColor

        let glassFill = dark ? UIColor.white.withAlphaComponent(0.13) : UIColor.white.withAlphaComponent(0.78)
        languageButton.setTitleColor(Glass.textPrimary, for: .normal)
        for b in [closeButton, pill, languageButton] {
            b.backgroundColor = glassFill
            b.layer.borderWidth = Glass.hairlineWidth
            b.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.12)
                                        : UIColor.black.withAlphaComponent(0.05)).cgColor
            b.layer.shadowColor = UIColor.black.cgColor
            b.layer.shadowOpacity = dark ? 0.28 : 0.10
            b.layer.shadowRadius = 8
            b.layer.shadowOffset = CGSize(width: 0, height: 2)
        }
        closeButton.tintColor = Glass.textPrimary
        pillLabel.textColor = Glass.textPrimary
        pillChevron.tintColor = Glass.textSecondary
        // ✓ in the text colour: black on light, white on dark.
        doneButton.backgroundColor = Glass.textPrimary
        doneButton.tintColor = dark ? UIColor(white: 0.07, alpha: 1) : .white
        doneButton.layer.shadowOpacity = 0
        status.textColor = Glass.textSecondary
        ribbon.ink = Glass.textPrimary
        menu?.applyPalette(accent: a)
        renderText(animatedFresh: false)
    }

    private static func blur(dark: Bool) -> UIBlurEffect {
        UIBlurEffect(style: dark ? .systemThinMaterialDark : .systemThinMaterialLight)
    }

    private func addPress(_ b: UIButton) {
        b.addAction(UIAction { _ in
            UIView.animate(withDuration: 0.12) { b.transform = CGAffineTransform(scaleX: 0.93, y: 0.93) }
        }, for: [.touchDown, .touchDragEnter])
        b.addAction(UIAction { _ in
            UIView.animate(withDuration: 0.18) { b.transform = .identity }
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    // MARK: In and out

    /// Fades the panel in over the keys, blurring them away (~0.25 s).
    func present(alongside: @escaping () -> Void) {
        isUp = true
        let effect: UIBlurEffect? = Glass.reduceTransparency ? nil : Self.blur(dark: Glass.chromeDark)
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.material.effect = effect
            self.contents.alpha = 1
            alongside()
        }
    }

    /// The keys come back; the panel goes when they are in.
    func dismiss(alongside: @escaping () -> Void) {
        isUp = false
        menu?.removeFromSuperview(); menu = nil
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState],
                       animations: {
            self.material.effect = nil
            self.contents.alpha = 0
            alongside()
        }, completion: { _ in
            if !self.isUp { self.removeFromSuperview() }
        })
    }

    // MARK: State

    func show(_ mode: Mode) {
        self.mode = mode
        var words = ""
        switch mode {
        case .opening:
            status.text = "Opening Glyf…"
        case .listening(let w):
            words = w
            // The moving river says it is listening (Arpit, 16 Dec).
            status.text = ""
        case .finishing(let w):
            words = w
            status.text = ""
        case .polishing(let w):
            words = w
            status.text = "Polishing…"
        case .notice(let line):
            status.text = line
            words = ""
            ribbon.level = 0
        }
        ribbon.calm = {
            if case .listening = mode { return false }
            return true
        }()
        ribbon.alpha = { if case .notice = mode { return 0.35 }; return 1 }()
        let notice: Bool = { if case .notice = mode { return true }; return false }()
        doneButton.isHidden = notice
        pill.isHidden = notice
        languageButton.isHidden = notice || VoiceLanguage.options().count < 2
        if notice { menu?.removeFromSuperview(); menu = nil }
        let canDone: Bool = {
            switch mode { case .listening, .polishing: return true; default: return false }
        }()
        doneButton.isEnabled = canDone
        doneButton.alpha = canDone ? 1 : 0.45
        let hadWords = hasWords
        setWords(words)
        setShimmer({ if case .polishing = mode { return true }; return false }())
        if hadWords != hasWords {
            relayout(animated: window != nil)
        } else {
            setNeedsLayout()
        }
    }

    func setLevel(_ v: Float) {
        if case .listening = mode { ribbon.level = v } else { ribbon.level = 0 }
    }

    private var hasWords: Bool { !shownText.isEmpty }

    private func setWords(_ text: String) {
        guard text != shownText else { return }
        // Where the new words begin: the recognizer revises its last words,
        // so only what differs from before is new.
        let common = zip(shownText, text).prefix(while: { $0 == $1 }).count
        freshFrom = common
        let old16 = Array(shownText.utf16), new16 = Array(text.utf16)
        let same16 = zip(old16, new16).prefix(while: { $0 == $1 }).count
        shownText = text

        guard !Glass.reduceMotion, ribbon.band.width > 0, case .listening = mode else {
            rising = [:]
            ribbon.clearRises()
            renderText(animatedFresh: true)
            return
        }
        // The recognizer keeps rewriting what it already sent ("We make" →
        // "Let me make", a comma, a capital). Rewritten letters show in place
        // at once; nothing in the air lands on a letter that changed, and
        // nothing already shown flies up again (Arpit, 16 Dec: letters piled
        // on top of each other after the text scrolled).
        let rewritten = Set(rising.keys.filter { $0 >= same16 })
        ribbon.drop(rewritten)
        for k in rewritten { rising[k] = nil }
        // Only letters past everything heard before are new and rise.
        let firstNew = max(same16, old16.count)
        renderText(animatedFresh: false)
        let places = letterPlaces(from: min(firstNew, rising.keys.min() ?? firstNew))
        let clipTop = textClip.convert(CGPoint.zero, to: ribbon).y - textLine * 0.5
        var at: [Int: CGPoint] = [:]
        var fresh: [(key: Int, ch: String, at: CGPoint)] = []
        for p in places {
            if p.key >= firstNew { fresh.append(p) } else if rising[p.key] != nil { at[p.key] = p.at }
        }
        // A letter whose place scrolled out of sight, or vanished, just shows.
        let lost = Set(rising.keys.filter { at[$0] == nil || at[$0]!.y < clipTop })
        ribbon.drop(lost)
        for k in lost { rising[k] = nil }
        ribbon.retarget(at)
        ribbon.rise(fresh, size: textSize)
        for f in fresh { rising[f.key] = f.ch.utf16.count }
        renderText(animatedFresh: false)
    }

    /// Where each character from a UTF-16 offset on is drawn in the text,
    /// as the river's view sees it: the same top-left the label draws it at.
    private func letterPlaces(from start: Int) -> [(key: Int, ch: String, at: CGPoint)] {
        guard let attr = textLabel.attributedText, attr.length > start else { return [] }
        let storage = NSTextStorage(attributedString: attr)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: textLabel.bounds.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let font = UIFont.systemFont(ofSize: textSize, weight: .medium)
        let ns = attr.string as NSString
        var out: [(key: Int, ch: String, at: CGPoint)] = []
        var i = start
        while i < ns.length {
            let r = ns.rangeOfComposedCharacterSequence(at: i)
            let ch = ns.substring(with: r)
            i = r.location + r.length
            if ch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let g = manager.glyphIndexForCharacter(at: r.location)
            let line = manager.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            let loc = manager.location(forGlyphAt: g)
            let topLeft = CGPoint(x: line.minX + loc.x, y: line.minY + loc.y - font.ascender)
            out.append((r.location, ch, textLabel.convert(topLeft, to: ribbon)))
        }
        return out
    }

    private func renderText(animatedFresh: Bool) {
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = textLine
        para.maximumLineHeight = textLine
        para.lineBreakMode = .byWordWrapping
        let font = UIFont.systemFont(ofSize: textSize, weight: .medium)
        let s = NSMutableAttributedString(string: shownText, attributes: [
            .font: font, .foregroundColor: Glass.textPrimary, .paragraphStyle: para,
        ])
        // Letters still rising stay clear here: the river draws them.
        let total16 = shownText.utf16.count
        for (k, n) in rising where k + n <= total16 {
            s.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(location: k, length: n))
        }
        if animatedFresh, freshFrom < shownText.count, !Glass.reduceMotion {
            let start = shownText.index(shownText.startIndex, offsetBy: freshFrom)
            let range = NSRange(start..., in: shownText)
            s.addAttribute(.foregroundColor, value: Glass.textPrimary.withAlphaComponent(0.42), range: range)
            settleWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                UIView.transition(with: self.textLabel, duration: 0.22, options: .transitionCrossDissolve) {
                    self.freshFrom = self.shownText.count
                    self.renderText(animatedFresh: false)
                }
            }
            settleWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
        }
        textLabel.attributedText = s
        layoutText()
    }

    private var textSize: CGFloat { bounds.height < 230 ? 21 : 24 }
    private var textLine: CGFloat { (textSize * 1.25).rounded() }

    private func setShimmer(_ on: Bool) {
        guard on else {
            textLabel.layer.mask = nil
            shimmer = nil
            textLabel.alpha = 1
            return
        }
        guard shimmer == nil else { return }
        if Glass.reduceMotion { textLabel.alpha = 0.55; return }
        let g = CAGradientLayer()
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 0.5)
        g.colors = [UIColor.black.withAlphaComponent(0.38).cgColor, UIColor.black.cgColor,
                    UIColor.black.withAlphaComponent(0.38).cgColor]
        g.locations = [-0.6, -0.3, 0]
        g.frame = textLabel.bounds.insetBy(dx: -40, dy: 0)
        let a = CABasicAnimation(keyPath: "locations")
        a.fromValue = [-0.6, -0.3, 0]
        a.toValue = [1, 1.3, 1.6]
        a.duration = 1.3
        a.repeatCount = .infinity
        g.add(a, forKey: "shimmer")
        textLabel.layer.mask = g
        shimmer = g
    }

    // MARK: Layout

    private func relayout(animated: Bool) {
        guard animated, !Glass.reduceMotion else { setNeedsLayout(); layoutIfNeeded(); return }
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState]) {
            self.layoutSubviews()
        }
    }

    private var topRow: CGRect {
        let top: CGFloat = bounds.height < 230 ? 7 : 10
        return CGRect(x: 0, y: top, width: bounds.width, height: Self.control)
    }

    static let control: CGFloat = 44

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        material.frame = bounds
        contents.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.frame = CGRect(x: -w * 0.1, y: -h * 0.35, width: w * 1.2, height: h * 1.1)
        floorWash.frame = CGRect(x: 0, y: h * 0.45, width: w, height: h * 0.55)
        edge.frame = CGRect(x: 0, y: 0, width: w, height: Glass.hairlineWidth)
        CATransaction.commit()

        let row = topRow, c = Self.control
        closeButton.frame = CGRect(x: 12, y: row.minY, width: c, height: c)
        doneButton.frame = CGRect(x: w - 12 - c, y: row.minY, width: c, height: c)
        for b in [closeButton, doneButton] { b.layer.cornerRadius = c / 2 }
        let labelW = ceil(pillLabel.intrinsicContentSize.width)
        let pillW = min(w - 2 * (c + 28), labelW + 18 + 8 + 12 + 16)
        let pillH: CGFloat = 40
        pill.frame = CGRect(x: (w - pillW) / 2, y: row.midY - pillH / 2, width: pillW, height: pillH)
        pill.layer.cornerRadius = pillH / 2
        pillLabel.frame = CGRect(x: 18, y: 0, width: pillW - 18 - 30, height: pillH)
        pillChevron.frame = CGRect(x: pillW - 30, y: 0, width: 16, height: pillH)
        languageButton.frame = CGRect(x: closeButton.frame.maxX + 10, y: row.midY - pillH / 2,
                                      width: 52, height: pillH)
        languageButton.layer.cornerRadius = pillH / 2

        let below = row.maxY
        // The river sits low from the first frame and never moves: it used
        // to start in the middle and drop once words came (Arpit, 16 Dec:
        // "keep it at the down place only from the beginning").
        let ribbonH: CGFloat = h < 230 ? 44 : 56
        let band = CGRect(x: 0, y: h - 18 - 4 - ribbonH, width: w, height: ribbonH)
        status.font = .systemFont(ofSize: hasWords ? 13 : 15, weight: .medium)
        status.frame = CGRect(x: 20, y: band.maxY, width: w - 40, height: h - band.maxY - 2)
        ribbon.frame = bounds
        ribbon.band = band
        // The words start right under the buttons, whole lines only, and
        // stop clear of the river (the river stays inside its band).
        let top = below + 4
        let room = max(0, band.minY - 6 - top)
        // Three lines at most, then the words scroll up: a fourth sat
        // too close to the river (Arpit, 16 Dec).
        let lines = min(3, max(1, floor(room / textLine)))
        textClip.frame = CGRect(x: 22, y: top, width: w - 44, height: lines * textLine)
        textClip.alpha = hasWords ? 1 : 0
        layoutText()
        if let menu { layoutMenu(menu) }
    }

    /// Words start at the top left; once they fill the room they scroll up,
    /// the newest line at the bottom and older ones fading at the top
    /// (Arpit, 16 Dec: "the text should start at the left top ... scroll up").
    private func layoutText() {
        let box = textClip.bounds
        guard box.width > 0 else { return }
        let need = ceil(textLabel.sizeThatFits(CGSize(width: box.width, height: .greatestFiniteMagnitude)).height)
        let target = CGRect(x: 0, y: min(0, box.height - need), width: box.width, height: need)
        let old = textLabel.frame
        if target.minY < old.minY - 0.5, old.width == target.width, window != nil, !Glass.reduceMotion {
            // A new line: the text slides up into it instead of jumping a
            // whole line in one frame (Arpit, 16 Dec: "it restarts ... make
            // it smooth"). The label takes its new height where it stands,
            // so the lines it had stay put, then glides to its new place.
            textLabel.frame = CGRect(x: 0, y: old.minY, width: target.width, height: target.height)
            UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.textLabel.frame = target
            }
        } else {
            textLabel.frame = target
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textFade.frame = box
        textFade.locations = [0, NSNumber(value: Double(min(0.5, textLine * 0.85 / max(1, box.height)))), 1]
        // Fade the top only when lines are hidden behind it.
        textFade.colors = need > box.height + 1
            ? [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
            : [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        shimmer?.frame = textLabel.bounds.insetBy(dx: -40, dy: 0)
        CATransaction.commit()
    }

    private func updatePill() {
        pillLabel.text = style.title
        pill.accessibilityLabel = "Style: \(style.title)"
        menu?.selected = style
        setNeedsLayout()
    }

    // MARK: Language

    private func updateLanguage() {
        languageButton.setTitle(VoiceLanguage.short(language), for: .normal)
        languageButton.accessibilityLabel = "Language: \(VoiceLanguage.name(language))"
    }

    /// One tap, the next of the person's languages (usually two: English
    /// and Hindi, so a tap is a switch).
    private func nextLanguage() {
        guard let next = VoiceLanguage.next(after: language, in: VoiceLanguage.options()),
              next != language else { return }
        language = next
        onLanguage?(next)
    }

    // MARK: Style menu

    private func toggleMenu() {
        if let menu {
            closeMenu(menu)
            return
        }
        let m = StyleMenu(selected: style, accent: accent)
        m.onPick = { [weak self] s in
            guard let self else { return }
            self.style = s
            self.onStyle?(s)
            if let menu = self.menu { self.closeMenu(menu) }
        }
        m.onDismiss = { [weak self] in
            guard let self, let menu = self.menu else { return }
            self.closeMenu(menu)
        }
        addSubview(m)
        menu = m
        layoutMenu(m)
        m.card.alpha = 0
        m.card.transform = CGAffineTransform(scaleX: 0.92, y: 0.92).translatedBy(x: 0, y: -8)
        UIView.animate(withDuration: Glass.reduceMotion ? 0.01 : 0.22, delay: 0,
                       usingSpringWithDamping: 0.86, initialSpringVelocity: 0) {
            m.card.alpha = 1
            m.card.transform = .identity
        }
    }

    private func closeMenu(_ m: StyleMenu) {
        menu = nil
        UIView.animate(withDuration: 0.16, animations: {
            m.card.alpha = 0
            m.card.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
        }, completion: { _ in m.removeFromSuperview() })
    }

    private func layoutMenu(_ m: StyleMenu) {
        m.frame = bounds
        let rows = CGFloat(VoiceLink.Style.allCases.count)
        let top = pill.frame.maxY + 6
        let rowH = min(40, floor((bounds.height - top - 8 - 8) / rows))
        let cardW: CGFloat = 214
        let cardH = rowH * rows + 8
        let y = min(top, bounds.height - cardH - 6)
        m.layoutCard(CGRect(x: (bounds.width - cardW) / 2, y: max(4, y), width: cardW, height: cardH), rowHeight: rowH)
    }
}

/// The pill's menu: the five styles, the current one ticked. A tap outside
/// closes it.
private final class StyleMenu: UIView {
    var onPick: ((VoiceLink.Style) -> Void)?
    var onDismiss: (() -> Void)?
    var selected: VoiceLink.Style { didSet { refreshTicks() } }

    let card = UIView()
    private let cardBlur = UIVisualEffectView(effect: nil)
    private var rows: [(VoiceLink.Style, UIButton, UIImageView, UILabel)] = []
    private var lines: [UIView] = []
    private var accent: UIColor

    init(selected: VoiceLink.Style, accent: UIColor) {
        self.selected = selected
        self.accent = accent
        super.init(frame: .zero)
        // The catcher behind the card: barely there, but touchable.
        backgroundColor = Glass.touchableGrid
        accessibilityIdentifier = "voice:style:menu"
        let catcher = UIButton(type: .custom)
        catcher.frame = .zero
        catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        catcher.addAction(UIAction { [weak self] _ in self?.onDismiss?() }, for: .touchUpInside)
        addSubview(catcher)
        self.catcher = catcher

        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowRadius = 18
        card.layer.shadowOffset = CGSize(width: 0, height: 6)
        cardBlur.layer.cornerRadius = 18
        cardBlur.layer.cornerCurve = .continuous
        cardBlur.clipsToBounds = true
        card.addSubview(cardBlur)
        addSubview(card)

        for (i, s) in VoiceLink.Style.allCases.enumerated() {
            let b = UIButton(type: .custom)
            b.accessibilityIdentifier = "voice:style:\(s.rawValue)"
            b.accessibilityLabel = s.title
            let tick = UIImageView(image: UIImage(systemName: "checkmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)))
            tick.contentMode = .center
            let label = UILabel()
            label.text = s.menuTitle
            label.font = .systemFont(ofSize: 17, weight: .regular)
            b.addSubview(tick)
            b.addSubview(label)
            b.addAction(UIAction { [weak self] _ in self?.onPick?(s) }, for: .touchUpInside)
            b.addAction(UIAction { [weak b] _ in b?.backgroundColor = Glass.fillSoft }, for: [.touchDown, .touchDragEnter])
            b.addAction(UIAction { [weak b] _ in b?.backgroundColor = .clear },
                        for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
            card.addSubview(b)
            rows.append((s, b, tick, label))
            if i > 0 {
                let line = UIView()
                card.addSubview(line)
                lines.append(line)
            }
        }
        applyPalette(accent: accent)
        refreshTicks()
    }

    private var catcher: UIButton?

    required init?(coder: NSCoder) { fatalError() }

    func applyPalette(accent: UIColor) {
        self.accent = accent
        let dark = Glass.chromeDark
        cardBlur.effect = Glass.reduceTransparency ? nil
            : UIBlurEffect(style: dark ? .systemThickMaterialDark : .systemThickMaterialLight)
        cardBlur.backgroundColor = Glass.reduceTransparency ? Glass.surfaceCard
            : (dark ? UIColor.white.withAlphaComponent(0.06) : UIColor.white.withAlphaComponent(0.55))
        card.layer.shadowOpacity = dark ? 0.45 : 0.16
        card.layer.borderWidth = Glass.hairlineWidth
        card.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.12)
                                       : UIColor.black.withAlphaComponent(0.06)).cgColor
        for (_, _, tick, label) in rows {
            tick.tintColor = Glass.chromeDark ? Glass.chipAccent : accent
            label.textColor = Glass.textPrimary
        }
        for l in lines { l.backgroundColor = Glass.strokeHairline }
    }

    private func refreshTicks() {
        for (s, b, tick, _) in rows {
            tick.isHidden = s != selected
            b.accessibilityTraits = s == selected ? [.button, .selected] : .button
        }
    }

    func layoutCard(_ frame: CGRect, rowHeight: CGFloat) {
        catcher?.frame = bounds
        card.frame = frame
        cardBlur.frame = card.bounds
        for (i, row) in rows.enumerated() {
            let y = 4 + CGFloat(i) * rowHeight
            row.1.frame = CGRect(x: 0, y: y, width: frame.width, height: rowHeight)
            row.2.frame = CGRect(x: 10, y: 0, width: 26, height: rowHeight)
            row.3.frame = CGRect(x: 40, y: 0, width: frame.width - 52, height: rowHeight)
            if i > 0 {
                lines[i - 1].frame = CGRect(x: 40, y: y, width: frame.width - 40, height: Glass.hairlineWidth)
            }
        }
    }
}

private extension UIColor {
    func mixed(with other: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t,
                       blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }
}
