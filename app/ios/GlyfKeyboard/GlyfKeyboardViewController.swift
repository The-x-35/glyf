import Speech
import AVFoundation
import UIKit
import os.log

/// iOS grants keyboard extensions arbitrary (often cached, oversized) heights
/// and ignores height constraints — an Apple-acknowledged issue with no
/// sanctioned fix. This root makes the granted size irrelevant: the real
/// keyboard is BOTTOM-ANCHORED at exactly its designed height, everything
/// above is transparent, and touches up there fall through to the host app.
/// Keystroke timing, for the latency work. A keyboard has to answer a key
/// inside a frame or it reads as lag — Fleksy measures ~19ms a key, the next
/// one out ~31ms, so anything over ~16ms of our own work is a problem.
/// Numbers go to the console: `log stream --predicate 'category == "perf"'`.
enum Perf {
    /// Flip off before shipping; the reads themselves are nearly free but
    /// the log line is not worth paying for in someone's pocket.
    static let on = false
    private static let log = Logger(subsystem: "so.glyf.keyboard", category: "perf")

    @inline(__always) static func mark() -> CFAbsoluteTime {
        on ? CFAbsoluteTimeGetCurrent() : 0
    }

    /// Milliseconds since `start`, to one decimal.
    @inline(__always) static func ms(_ start: CFAbsoluteTime) -> Double {
        ((CFAbsoluteTimeGetCurrent() - start) * 1000 * 10).rounded() / 10
    }

    static func say(_ what: String) {
        guard on else { return }
        log.log("GLYF_PERF \(what, privacy: .public)")
    }

    /// How many times this event reached across into the host app. Free on
    /// the simulator, the dominant cost on a phone — so it is counted rather
    /// than timed, and the count is what to keep down.
    nonisolated(unsafe) private static var hostReads = 0

    @inline(__always) static func countHostRead() {
        if on { hostReads += 1 }
    }

    static func reportHostReads() {
        guard on else { return }
        log.log("GLYF_PERF hostReads=\(hostReads, privacy: .public)")
        hostReads = 0
    }
}

final class PassThroughRoot: UIView {
    var contentHeight: CGFloat = 260

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if point.y < bounds.height - contentHeight { return nil }
        return super.hitTest(point, with: event)
    }
}

/// Composition root for the Glyf keyboard (M1+M2).
/// One blur backdrop for the whole surface (§5.2), toolbar + key grid,
/// and three overlay surfaces: GlyfShell (§6.3), GlyfBar (§6.4), EmojiBoard.
/// The keyboard NEVER holds provider keys and never signs (§1.5/§1.6).
final class GlyfKeyboardViewController: UIInputViewController {

    private let log = Logger(subsystem: "so.glyf.keyboard", category: "lifecycle")
    private static var appearances = 0

    // Surfaces
    /// Autolayout content root: iOS derives the keyboard's height from what
    /// it can MEASURE. Manual-frame children give it nothing, so this view is
    /// pinned to all edges and carries the required height constraint — the
    /// system then adopts exactly totalHeight. (Manual frames continue inside.)
    private let content = UIView()
    private var backdrop: UIView!
    private let toolbar = GlyfToolbar()
    private let keyboardView = KeyboardView()
    private var shell: GlyfShell?
    private var bar: GlyfBar?
    /// Hold space on typed text → act on it (ActSurface, POST /act).
    private var act: ActSurface?
    /// A recent copy waiting above the toolbar (Acti's copied-context card).
    private var clipStrip: ClipContextStrip?
    private var actTask: URLSessionDataTask?
    private var actInput: (before: String, after: String)?
    /// Set when a bound letter's skill is running in the act surface.
    private var actSkill: (glyfId: String, letter: String?)?
    /// A bar run's own name (the prompt itself) and its vars.
    private var actSkillTitle: String?
    private var actVars: [String: String] = [:]
    /// What a suggestion chip promised to do; nil lets the server decide.
    private var actIntent: String?
    /// The text the run reads (field text, or the clipboard for a skill).
    private var actRunInput = ""
    private var actHasResult = false
    private var actAccepted = false
    /// Free models answer late or not at all a few times an hour. One run
    /// gets one quiet second try before the person is told anything.
    private var actRetryBudget = 0
    private var emoji: EmojiBoard?
    /// Gboard's clipboard: its own header, pinned and recent as card columns.
    private var clipboardPanel: ClipboardPanel?
    /// g menu → Games: Snake and Chomp over the key area.
    private var games: GamesSurface?
    private var calculator: CalculatorSurface?
    /// Pay → UPI (India): who, how much, then the person's UPI app.
    private var upi: UpiPaySurface?
    /// A copied UPI ID, link or QR the strip's Pay chip opens the form with.
    private var pendingUpi: UpiLink.Payment?
    /// The paywall card a Plus tool shows on the free plan.
    private var locked: LockedSurface?
    private var pay: PaySurface?
    /// What the pay strip opens with (set right before setSurface(.pay)).
    private var pendingPay: PaySurface.Intent?
    /// A Sell from the market card: the token the pay panel pays with.
    private var pendingPayWith: (mint: String, symbol: String)?
    /// A token's CoinGecko card over the keys: price, chart, Buy and Sell.
    private var market: MarketSurface?
    private var pendingMarket: (mint: String, symbol: String, price: String?)?
    /// A trade said in words, over the keys: Uniswap, Jupiter or Definitive
    /// Flash, signed in the person's own wallet app.
    private var trade: TradeSurface?
    private var pendingTrade: TradeIntent?
    /// The group pot over the keys (a Sputnik DAO): a look, or a payout to propose.
    private var pot: PotSurface?
    private var pendingPot: (ask: PotAsk, dao: String)?
    private var connector: ConnectorSurface?
    /// The Calendar tool: a month and the chosen day's events.
    private var calendarView: CalendarSurface?
    private var search: SearchSurface?
    private var translatePanel: TranslatePanel?
    private var shortenPanel: ShortenPanel?
    private var noteEdit: NoteEditSurface?
    /// What the editor strip opens on (set right before setSurface(.noteEdit)).
    private var pendingEdit: NoteEditSurface.Edit?
    /// A link Shorten link's box opens with (one copied in Glyf).
    private var pendingShortenLink: String?
    /// §6.13 T — persistent strip above the toolbar while enabled.
    private var hud: TranslationHUD?
    /// Voice typing's panel over the strip and keys, while an utterance is
    /// open (VoiceLink).
    private var voicePanel: VoicePanel?
    /// The utterance the panel shows.
    private var voiceUtterance: String?
    /// While the panel is up: reads the app's state between its notes, and
    /// notices a heartbeat that stopped.
    private var voicePoll: Timer?
    private var voiceObserving = false
    private var voiceOpenedAt: Double = 0
    /// The heartbeat of the app's last error line already shown.
    private static var voiceErrorShown: Double = 0
    /// Between viewDidAppear and viewWillDisappear.
    private var voiceVisible = false
    /// Bumped to drop a style run that no longer applies (✕, a new go).
    private var voiceRun = 0
    /// The panel's notice closes itself after a moment.
    private var voiceNoticeClose: DispatchWorkItem?
    /// Set while a style runs: puts the words in (the rewrite, or nil for as said).
    private var voicePendingInsert: ((String?) -> Void)?
    /// Voice heard in place by the keyboard's own microphone (KeyboardVoice),
    /// and whether an utterance is going through it now.
    private var localVoice: KeyboardVoice?
    private var localVoiceActive = false
    private var localVoiceFinishing = false
    /// The keyboard's microphone failed to open once in this process
    /// (Lockdown Mode, say): the mic opens Glyf instead from then on.
    private static var inKeyboardVoiceBroken = false
    /// §6.13 R — transient overlay over the keys, not a Surface.
    private var tonesPopup: TonesPopup?
    /// §6.15: did the user act on the bar's result (Replace/Insert/Copy)?
    /// Text around the cursor, mirrored for the length of a space-bar glide.
    private var cursorMirror: CursorMirror?
    private var lastCursorAdjust: CFTimeInterval = 0

    private enum Surface: Equatable { case none, shell, bar, emoji, connector(String), search, translate, shorten, noteEdit, act, clipboard, games, pay, trade, pot, market, calculator, locked(String), upi }
    private var surface: Surface = .none

    /// When set, key input routes into an inline editor (bar prompt / emoji search).
    private weak var inlineTarget: InlineEditor?

    // Typing: suggestions, autocorrect, next word, learning (Engine/Typing)
    private var typing: TypingEngine? { TypingStore.shared.engine }
    /// The last letter odds asked for (kbLetterOdds), keyed by the word and the one before.
    var letterOddsCache: (key: String, odds: [UInt32: Float]?)?
    private struct Correction {
        let original: String
        let replacement: String
        /// Engine corrections teach on undo; shorthand expansions don't.
        let fromEngine: Bool
        /// What came before the caret right after the correction and its
        /// space went in. Undo works from exactly there: anything written,
        /// deleted or moved to since leaves the correction behind.
        var anchor: String? = nil
        /// What came after the fix at the anchor: its space, or the
        /// punctuation that made the fix and then a space (WordTracker.undoTail).
        var tail = ""
    }
    private var lastCorrection: Correction?

    /// Engine corrections of the last few minutes. Going back into one and
    /// typing the original again is a "no": the word stays as typed and is
    /// learned (user, 2026-09-29: "cutee" became "cute", was deleted and
    /// typed again, and became "cute" every time). A typo typed twice
    /// ("teh") is still fixed: its correction was never gone back into.
    private struct RecentFix {
        let original: String
        let replacement: String
        let at: Date
        var touched = false
    }
    private var recentFixes: [RecentFix] = []

    /// The last correction, while the caret is still right after it and its
    /// space. Otherwise a backspace that later reaches the same word in other
    /// text ("free" in a pasted line) would swap it back.
    private func undoableCorrection(before: String?) -> Correction? {
        guard let corr = lastCorrection, let anchor = corr.anchor, let before,
              before == anchor, !corr.tail.isEmpty, before.hasSuffix(corr.replacement + corr.tail) else { return nil }
        return corr
    }
    /// Where each letter of the word being typed was touched.
    private var wordTouches: [(Float, Float)?] = []
    private var wordTouchesFor = ""
    private var lastSpaceTap: Date = .distantPast
    /// Glide typing (Arpit, 2026-10-07): the decoder over the base
    /// dictionary, the word a glide just put in (one backspace takes it all
    /// back, a tap swaps it), and the guesses the strip shows for it while
    /// the caret stays put.
    private var glideDecoder: GlideDecoder?
    private var glide: GlideState?
    private var glideStrip: (anchor: String, words: [String])?

    private var heightConstraint: NSLayoutConstraint?
    private var viewHeightConstraint: NSLayoutConstraint?
    private var didBuild = false
    var deliveryInFlight = false
    var deliveryRetries = 0

    // MARK: Heights

    private var keysHeight: CGFloat {
        // An iPhone on its side gets the shorter rows Apple's keyboard has
        // there: portrait's rows left the app about 100 of its 402pt.
        if traitCollection.verticalSizeClass == .compact {
            let numberRow = SettingsStore.current.numberRow && !keyboardView.context.isPad
            return Glass.sidewaysKeysHeight + (numberRow ? Glass.sidewaysNumberRowExtra : 0)
        }
        // The key region is the system keyboard's own, which is taller on
        // Plus/Max-class phones — never a number baked in for one device.
        // The keys' own width: the content's, which reaches past a view iOS
        // narrowed (the iPhone Duo).
        let w = content.bounds.width > 0 ? content.bounds.width
              : view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
        let base = Glass.keysHeight(width: w)
        // A digit pad is Apple's four rows whatever the number-row setting.
        let numberRow = SettingsStore.current.numberRow && !keyboardView.context.isPad
        return numberRow ? base + Glass.numberRowExtra(width: w) : base
    }

    /// §6.13 T: the Translation HUD adds a 44pt strip while enabled — never
    /// in secure fields (§11.9), never under another surface.
    private var hudActive: Bool {
        // Retired 16 Dec 2026: Translate is Gboard's card now (TranslatePanel).
        false
    }

    private var totalHeight: CGFloat {
        let base = Glass.toolbarHeight + keysHeight
        switch surface {
        // Translate takes the strip's place rather than adding a row over it.
        case .none:
            return base
        case .emoji:
            // Apple's emoji keyboard stands a little taller than its letters,
            // and searching it keeps that height: the strip (field + one row
            // of results) takes the toolbar's place and the extra, so the
            // letter keys come up exactly where they always are.
            return base + EmojiBoard.extraHeight
        // Panels take the key area instead of growing the keyboard, exactly
        // like the website: the keys never move, so muscle memory holds.
        // Ask Glyf keeps the keys live under it; its chips row adds height.
        case .bar:
            return base + (bar?.extraHeight ?? 0)
        // While typing a query the keys stay live under a strip; results
        // become a panel over the keys. The same height either way, so the
        // keyboard never jumps while you search.
        case .search:
            return base + (search?.extraHeight ?? 0)
        // Gboard's cards over the keys: the languages and the box (the
        // language list takes the same room), or the link box.
        case .translate: return base + max(0, TranslatePanel.stripHeight - Glass.toolbarHeight)
        case .shorten: return base + max(0, ShortenPanel.stripHeight - Glass.toolbarHeight)
        // The note's strip takes the toolbar's place (it is hidden), so
        // the keys keep their own height instead of stretching.
        case .noteEdit: return base + NoteEditSurface.stripHeight - Glass.toolbarHeight
        // Paying is a panel over the keys; typing the amount collapses it
        // to a strip with the digits below, like a New Event title.
        case .pay where pay?.editingAmount == true: return base + PaySurface.editStripHeight
        // Buy's cards and button get room to breathe instead of squeezing
        // into the keys' 216pt (Arpit, 16 Dec: "the buy button is being cut",
        // "take more space in the keyboard").
        case .pay: return base + PaySurface.extraHeight
        // A trade value or a token search being typed: a strip over the keys.
        case .trade where trade?.editStripHeight != nil: return base + (trade?.editStripHeight ?? 0)
        case .upi where upi?.editStripHeight != nil: return base + (upi?.editStripHeight ?? 0)
        case .pot where pot?.editStripHeight != nil: return base + (pot?.editStripHeight ?? 0)
        // A New Event title being typed: its strip rides over the keys, like
        // emoji search.
        case .connector where calendarView?.editingTitle == true:
            return base + EventComposer.editStripHeight
        case .shell, .connector, .act, .clipboard, .games, .trade, .pot, .market, .locked, .upi: return base
        // Five rows of keys under the sum: a little taller than the letters.
        case .calculator: return base + CalculatorSurface.extraHeight
        case .upi: return base + UpiPaySurface.extraHeight
        }
    }

    // MARK: Lifecycle

    override func loadView() {
        view = PassThroughRoot()
        view.backgroundColor = .clear
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // A plan chip says when the calendar already has something then.
        EventParse.busyNote = { plan in
            guard CalendarWriter.canRead else { return nil }
            return EventParse.busyNote(for: plan, events: CalendarWriter.events(from: plan.start, to: plan.end))
        }
        log.log("GLYF_KB viewDidLoad")
        // The settings file changed under us (the app's Keyboard screen, the
        // tour, our own shell): whichever check noticed, the keyboard that is
        // up takes the new look, bindings and appearance. Deferred a turn so
        // a rebuild never lands inside the caller that did the noticing.
        NotificationCenter.default.addObserver(
            forName: SettingsStore.changedNote, object: nil, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { self?.settingsChanged() }
        }
        // What a UIPasteControl is allowed to hand us. Without this the
        // control stays disabled however much is on the clipboard.
        let paste = UIPasteConfiguration(forAccepting: NSString.self)
        paste.addTypeIdentifiers(forAccepting: UIImage.self)
        pasteConfiguration = paste
        // A mail at the temp address, while it is watched: the strip offers
        // its code, or the mail.
        TempMailWatcher.shared.onNewMail = { [weak self] mail in
            guard let self else { return }
            self.mailChip = (.tempMail(id: mail.id, from: mail.from, code: mail.code), Date())
            self.updateCandidates()
        }
        TempMailWatcher.shared.onNotice = { [weak self] text in
            guard let self else { return }
            KeyboardToast.show(in: self.content, text: text)
        }
        NotificationCenter.default.addObserver(forName: TempMailWatcher.changed, object: nil,
                                               queue: .main) { [weak self] _ in
            // The address ended: its mail's chip goes with it.
            guard let self, self.mailChip != nil, TempMailWatcher.shared.state == nil else { return }
            self.mailChip = nil
            self.updateCandidates()
        }
    }

    /// Where every system paste button in the keyboard lands.
    override func paste(itemProviders: [NSItemProvider]) {
        acceptPasted(itemProviders)
    }

    /// The keyboard type the traits were last read for, so a focus moving
    /// between fields (Safari's next arrow) is noticed without resetting the
    /// page on every keystroke.
    private var lastKeyboardType: UIKeyboardType?

    /// What the field says about its keys: a return key that names its
    /// action, and WebKit's number fields (numbers-and-punctuation), which
    /// Apple's keyboard opens on the 123 page. A new field starts on the
    /// letters, the way the system keyboard does.
    private func adoptFieldTraits(fresh: Bool) {
        let type = textDocumentProxy.keyboardType
        keyboardView.returnFace = Self.returnFace(for: textDocumentProxy.returnKeyType)
        // Apple greys the key while a field that enables it automatically is
        // empty. Drawn only: the proxy's view of the text can lag, and a
        // return that does nothing would be worse than one drawn a shade off.
        keyboardView.returnEnabled = textDocumentProxy.enablesReturnKeyAutomatically != true
            || textDocumentProxy.hasText
        guard fresh || type != lastKeyboardType else { return }
        lastKeyboardType = type
        keyboardView.setMode(type == .numbersAndPunctuation ? .symbols1 : .letters)
    }

    /// Apple's return key for each action, measured on the iOS 26.5
    /// simulator (web fields with each enterkeyhint, Safari's address bar)
    /// and on an iPhone 16 Pro: go, search, send and done are blue with a
    /// white glyph, next is a chevron, plain return is the ⏎ glyph. Symbol
    /// sizes are matched to Apple's ink (go 17.3 x 14pt, search 18 x 18.3,
    /// send 14 x 17.3, done 16 x 15.7, next 6.7 x 16). The rest were not
    /// measured and keep their word.
    static func returnFace(for type: UIReturnKeyType?) -> ReturnFace {
        switch type {
        case .go:
            return ReturnFace(symbol: "arrow.right", pointSize: 18.5, weight: .medium, primary: true)
        case .search, .google, .yahoo:
            return ReturnFace(symbol: "magnifyingglass", pointSize: 19, weight: .light, primary: true)
        case .send:
            return ReturnFace(symbol: "arrow.up", pointSize: 18.5, weight: .medium, primary: true)
        case .done:
            return ReturnFace(symbol: "checkmark", pointSize: 18.5, weight: .medium, primary: true)
        case .next:
            return ReturnFace(symbol: "chevron.right", pointSize: 19, weight: .light)
        case .join: return ReturnFace(text: "join")
        case .route: return ReturnFace(text: "route")
        case .continue: return ReturnFace(text: "continue")
        case .emergencyCall: return ReturnFace(text: "call")
        default: return .plain
        }
    }

    /// Apple behavior: the keyboard follows the HOST (field appearance /
    /// system style). A forced light or dark is not offered on the iPhone
    /// any more: iOS draws the band above the keyboard and the globe bar
    /// below it in the host's colour, so a board forced the other way looked
    /// cut off between them (user, 2026-09-27). A choice saved before is
    /// ignored.
    private func resolveAppearance() {
        let pref = "auto"
        // The host's keyboardAppearance is resolved once, when the field
        // takes focus: Messages opened in dark mode keeps reporting .dark
        // after the phone switches to light. The trait (which the system
        // sheet follows) does change, so after a live flip it wins.
        // The host's appearance is the trait ABOVE our view: our own
        // override (set a few lines down) reaches our view and everything
        // in it, and reading it back here would make a forced dark look
        // like a dark host, dropping the sheet we paint for the difference.
        if let above = view.superview?.traitCollection {
            hostTraitDark = above.userInterfaceStyle == .dark
        } else if overrideUserInterfaceStyle == .unspecified {
            hostTraitDark = traitCollection.userInterfaceStyle == .dark
        }
        let traitDark = hostTraitDark
        // The sheet iOS draws behind the keys follows the host's trait. The
        // field's keyboardAppearance can be stale: Messages focused in dark
        // keeps reporting .dark after the phone turns light, even when the
        // keyboard comes back later, which drew dark keys on a light sheet
        // and the strip's words white on white (Arpit, 2026-10-01: "not
        // visible"). So once the host's trait can be read it decides; the
        // field's word counts only before then.
        let hostDark = view.superview != nil || appearanceFlipped
            ? traitDark
            : textDocumentProxy.keyboardAppearance == .dark || traitDark
        let dark = pref == "dark" || (pref == "auto" && hostDark)
        let theme = SettingsStore.current.keyTheme ?? "glass"
        // Painted boards (the colour and gradient themes) are retired for
        // now: iOS draws its own band above every keyboard that nothing can
        // paint, so a coloured board looked cut off under it. One picked
        // before stays in settings and is ignored (user, 2026-09-27).
        let bg = ""
        let borders = SettingsStore.current.keyBorders ?? false
        let dim = SettingsStore.current.themeBrightness ?? 0
        // A keyboard theme (docs/THEMES.md): keys, glyphs, popup, chip, dot,
        // shadows, borders, face and sound; never a board, never a size.
        // Its font and sounds load only while it is the one picked.
        let skin = KeyboardTheme.named(SettingsStore.current.skin)
        ThemeSound.shared.allowed = (SettingsStore.current.skinSound ?? true) && hasFullAccess
        overrideUserInterfaceStyle =
            pref == "light" ? .light : pref == "dark" ? .dark : .unspecified
        // iOS draws the sheet for the HOST's appearance whatever we say, so a
        // forced light or dark that disagrees with it paints its own sheet;
        // in auto the host's sheet is right and nothing is painted.
        forcedSheet = (pref != "auto" && dark != hostDark) ? Glass.sheetPaint(dark: dark) : nil
        backdrop?.backgroundColor = forcedSheet ?? .clear
        if Glass.isDark != dark || Glass.keyTheme != theme
            || Glass.themeBg != bg || Glass.keyBorders != borders
            || Glass.themeDim != dim || Glass.skin?.id != skin?.id {
            Glass.isDark = dark
            Glass.keyTheme = theme
            Glass.themeBg = bg
            Glass.keyBorders = borders
            Glass.themeDim = dim
            if Glass.skin?.id != skin?.id {
                Glass.skin = skin
                ThemeFonts.activate(skin?.font)
                ThemeSound.shared.load(skin?.sound.roles.isEmpty == false ? skin?.sound : nil)
                if skin?.keyTexture == nil { ThemeTextures.release() }
                // The last theme's faces and texture tiles go with it.
                KeyFaces.release()
            }
            refreshPalette()
        }
    }

    /// A look, appearance or binding changed on disk: apply what differs
    /// (both calls are no-ops when nothing did).
    private func settingsChanged() {
        guard didBuild else { return }
        keyboardView.refreshBindings()
        resolveAppearance()
    }

    /// Re-skins the long-lived chrome after an appearance flip; transient
    /// surfaces pick the palette up on their next open.
    private func refreshPalette() {
        guard didBuild else { return }
        toolbar.applyPalette()
        keyboardView.rebuild()
        applyBoardPaint()
        emoji?.applyPalette()
        voicePanel?.applyPalette()
    }

    /// The painted board of a colour or gradient theme.
    private var boardLayer: CAGradientLayer?

    /// A colour or gradient theme paints the board the tiles in the app
    /// promise (Gboard's themes do the same); with none, the system's own
    /// sheet shows through, or the forced one when the person overrode the
    /// host's appearance.
    private func applyBoardPaint() {
        guard let backdrop else { return }
        let colors = Glass.boardColors
        guard !colors.isEmpty else {
            boardLayer?.removeFromSuperlayer()
            boardLayer = nil
            backdrop.backgroundColor = forcedSheet ?? .clear
            return
        }
        let layer = boardLayer ?? CAGradientLayer()
        layer.frame = backdrop.bounds
        layer.colors = (colors.count == 1 ? [colors[0], colors[0]] : colors).map(\.cgColor)
        layer.startPoint = CGPoint(x: 0, y: 0)
        layer.endPoint = CGPoint(x: 1, y: 1)
        if boardLayer == nil { backdrop.layer.insertSublayer(layer, at: 0) }
        boardLayer = layer
        backdrop.backgroundColor = .clear
    }

    /// Set once light/dark changes while the keyboard is up; cleared when it
    /// goes away, so the next field's own appearance is read fresh.
    private var appearanceFlipped = false

    /// The last appearance the host handed down (see resolveAppearance).
    private var hostTraitDark = false

    /// The sheet we paint when the person forces an appearance the host does
    /// not have; nil (transparent) whenever the host's own sheet is right.
    private var forcedSheet: UIColor?

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        sideInsets()
        // Turned on its side, or back: the rows change height with it.
        if didBuild, previous?.verticalSizeClass != traitCollection.verticalSizeClass {
            applySurfaceLayout(animated: false)
        }
        guard let before = previous?.userInterfaceStyle,
              before != traitCollection.userInterfaceStyle else { return }
        if before != .unspecified { appearanceFlipped = true }
        resolveAppearance()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        SettingsStore.invalidate()
        recentFixes = []   // another field: its corrections are not these
        // The translate strip belongs to the session it was opened in. Left
        // persisted it greets the next app as an unexplained empty band.
        if SettingsStore.current.translationHUD == true {
            SettingsStore.update { $0.translationHUD = false }
            hud?.removeFromSuperview()
            hud = nil
        }
        VaultStore.shared.invalidate() // the app may have edited the vault
        seedOwnNames()
        resolveAppearance() // BEFORE building — tokens feed every surface
        if !didBuild {
            didBuild = true
            build()
            toolbar.applyPalette()
        }
        if heightConstraint == nil {
            let c = content.heightAnchor.constraint(equalToConstant: totalHeight)
            c.priority = .required
            c.isActive = true
            heightConstraint = c
        }
        // Best-effort: ask nicely for the exact height too (999 — if iOS
        // adopts it there is zero dead zone; if not, bottom-anchoring wins).
        if viewHeightConstraint == nil {
            let v = view.heightAnchor.constraint(equalToConstant: totalHeight)
            v.priority = UILayoutPriority(999)
            v.isActive = true
            viewHeightConstraint = v
        }
#if DEBUG
        startDebugTapWatch()
#endif
        keyboardView.needsGlobe = needsInputModeSwitchKey
        // A keyboard coming back for a field starts on the letters: a menu,
        // clipboard or answer panel left open last time would greet the next
        // field with something it never asked for.
        if didBuild, surface != .none { setSurface(.none, animated: false) }
        keyboardView.context = fieldContext
        log.log("GLYF_KB ctx autocap=\(self.textDocumentProxy.autocapitalizationType?.rawValue ?? -1) kbType=\(self.textDocumentProxy.keyboardType?.rawValue ?? -1)")
        adoptFieldTraits(fresh: true)
        keyboardView.rebuild()
        keyboardView.refreshBindings()
        toolbar.reloadItems()
        hud?.refreshTarget() // the app may have changed the target language
        refreshClipStrip(animated: false)
        applySurfaceLayout(animated: false)
        syncAutoShift()
        wordTouches = []
        wordTouchesFor = ""
        TypingStore.shared.letterRows = LetterLayout(id: SettingsStore.current.keyLayout).rows
        TypingStore.shared.prepare(
            hasFullAccess: hasFullAccess,
            lexicon: { [weak self] done in self?.requestSupplementaryLexicon(completion: done) },
            ready: { [weak self] _ in
                // The engine may load after viewWillAppear's seeding ran.
                self?.seedOwnNames()
                self?.updateCandidates()
                self?.glideDecoderReady()?.warm()
            })
    }

#if DEBUG
    private var debugTapTimer: Timer?
    private var lastDebugTapSeq = -1

    /// Watches the App Group for a point to tap, so gap coordinates can be
    /// driven from the command line during testing. DEBUG only.
    private func startDebugTapWatch() {
        debugTapTimer?.invalidate()
        debugTapTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) {
            [weak self] _ in
            guard let self else { return }
            self.runDebugVaultTool()
            self.runDebugType()
            guard let d = AppGroupStore.readJSON(name: "debug-tap.json"),
                  let seq = d["seq"] as? Int, seq != self.lastDebugTapSeq,
                  let x = d["x"] as? Double, let y = d["y"] as? Double else { return }
            self.lastDebugTapSeq = seq
            // Consume it: a left-behind point replays on every appearance.
            AppGroupStore.writeJSON(["seq": seq, "done": true], name: "debug-tap.json")
            self.keyboardView.debugTap(at: CGPoint(x: x, y: y))
        }
    }

    private var lastDebugTypeSeq = -1

    /// Types scripted text through the real keys, from debug-type.json
    /// {seq, text, dx}: each letter is a tap on its key (moved dx key
    /// pitches, to land near an edge), so tap areas, autocorrect, learning
    /// and the strip all run as for a finger; a space is the space bar and
    /// anything else goes in as typed. DEBUG only.
    private func runDebugType() {
        guard let d = AppGroupStore.readJSON(name: "debug-type.json"),
              let seq = d["seq"] as? Int, seq != lastDebugTypeSeq, let text = d["text"] as? String else { return }
        lastDebugTypeSeq = seq
        AppGroupStore.writeJSON(["seq": seq, "done": true], name: "debug-type.json")
        let dx = CGFloat(d["dx"] as? Double ?? 0)
        for (i, ch) in text.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18 * Double(i)) { [weak self] in
                guard let self else { return }
                if ch == " " {
                    self.kbSpaceTapped()
                } else if ch.isLetter, let p = self.keyboardView.debugPoint(forChar: String(ch), dx: dx) {
                    self.keyboardView.debugTap(at: p)
                } else {
                    self.kbInsert(String(ch))
                }
            }
        }
    }

    /// The label a detail set aside by "stash" carries (Android's twin).
    private static let stashed = "qa-stash:"

    /// Scenario tools on the vault, from debug-vault.json (DEBUG only, the
    /// twin of Android's stash, unstash, dropdetail and snippet). "stash"
    /// sets every detail of one kind aside, so the email a scenario adds from
    /// the keys is the one offered; they stay in the vault as Other under a
    /// marked label, so a crash in between loses nothing. "unstash" puts them
    /// back; "dropdetail" removes the detail a scenario added, by its value;
    /// "adddetail" saves one (a kind, a label, a value) without the keys;
    /// "snippet" keeps ";qa=See you" or lets ";qa=" go.
    private func runDebugVaultTool() {
        guard let d = AppGroupStore.readJSON(name: "debug-vault.json"),
              d["done"] as? Bool != true, let op = d["op"] as? String else { return }
        AppGroupStore.writeJSON(["done": true], name: "debug-vault.json")
        let store = VaultStore.shared
        store.invalidate()
        if op == "snippet" {
            let pair = (d["text"] as? String ?? "").split(separator: "=", maxSplits: 1,
                                                          omittingEmptySubsequences: false)
            guard pair.count == 2 else { return }
            if pair[1].isEmpty {
                store.deleteSnippet(trigger: String(pair[0]))
            } else {
                _ = store.upsertSnippet(trigger: String(pair[0]), text: String(pair[1]))
            }
            return
        }
        if op == "adddetail" {
            _ = store.upsertField(id: nil, kind: d["kind"] as? String ?? "custom",
                                  label: d["label"] as? String ?? "", value: d["value"] as? String ?? "")
            return
        }
        for f in store.load().fields {
            switch op {
            case "stash" where f.kind == d["kind"] as? String:
                _ = store.upsertField(id: f.id, kind: "custom",
                                      label: "\(Self.stashed)\(f.kind):\(f.label)", value: f.value)
            case "unstash" where f.label.hasPrefix(Self.stashed):
                let parts = f.label.dropFirst(Self.stashed.count).split(separator: ":", maxSplits: 1,
                                                                         omittingEmptySubsequences: false)
                _ = store.upsertField(id: f.id, kind: String(parts.first ?? "custom"),
                                      label: parts.count > 1 ? String(parts[1]) : "", value: f.value)
            case "dropdetail" where f.value == d["value"] as? String:
                store.deleteField(id: f.id)
            default:
                break
            }
        }
    }
#endif

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
#if DEBUG
        debugTapTimer?.invalidate()
        debugTapTimer = nil
#endif
        appearanceFlipped = false
        stopTourWatch()
        voiceVisible = false
        voiceKeyboardLeaving()
        // A chip's colours stop turning with the keyboard away.
        toolbar.setMagicRunning(false)
        TempMailWatcher.shared.setVisible(false)
        TypingStore.shared.saveNow()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        runDebugShotsIfAsked()
        // Setup milestones, counts only (Funnel).
        Funnel.mark("keyboard_opened")
        if hasFullAccess { Funnel.mark("full_access") }
        // Back from the app the mic opened: pick up what it is hearing.
        voiceVisible = true
        voiceResume()
        // On screen now: the host's trait can be read, and it may overrule
        // the guess made before the view had a superview.
        resolveAppearance()
        toolbar.setMagicRunning(true)
        TempMailWatcher.shared.fullAccess = hasFullAccess
        TempMailWatcher.shared.setVisible(true)
        Self.appearances += 1
        log.log("GLYF_KB height=\(self.view.bounds.height) target=\(self.totalHeight)")
        let mb = MemoryLogger.logAppearance(Self.appearances)
        AppGroupStore.writeKeyboardPing(
            appearance: Self.appearances, footprintMB: mb, hasFullAccess: hasFullAccess)
        ClipboardStore.fullAccessHint = hasFullAccess && !isSecureField
        // Nothing reads the pasteboard here on purpose: a read the person
        // did not ask for raises Apple's "Allow Paste" alert every single
        // time. The copied-text strip offers a Paste button instead (a
        // system UIPasteControl, no alert), and that is what fills history.
        // The Clipboard screen reads too, since opening it is the ask.
        // Every time the keyboard opens it asks the server which plan this
        // account is on; that, never the settings file, unlocks paid tools.
        // Without Full Access iOS gives it no network: a ticket the server
        // signed earlier still counts, else free.
        // Voice: the dictation model looked for and the microphone page
        // loaded now, so the first tap on the mic hears at once.
        if hasFullAccess, !isSecureField, KeyboardVoice.permitted {
            KeyboardVoice.prepare()
            if localVoice == nil {
                let voice = KeyboardVoice()
                voice.attach(to: view)
                localVoice = voice
            }
        }
        if hasFullAccess {
            BackendClient.shared.fetchRemaining(planChanged: { [weak self] in
                self?.planDidChange()
            }) { [weak self] n in
                self?.toolbar.setRunsRemaining(n)
            }
        }
        toolbar.setRunsRemaining(GlyfCatalog.cachedRunsRemaining())
        showPayOutcomeIfFresh()
        startTourWatch()
        // Host input sessions (Flutter especially) finish attaching a beat
        // AFTER viewDidAppear — inserting immediately loses the text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.deliverPendingResult()
        }
    }

    /// The server's plan moved while the keyboard was up: what it shows
    /// follows (locked menu rows, bound keys, the strip).
    private func planDidChange() {
        keyboardView.refreshBindings()
        toolbar.reloadItems()
        if case .locked = surface { setSurface(.none, animated: false) }
        _ = updateSmartChip()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        layoutSurfaces()
        if let boardLayer, boardLayer.frame != backdrop.bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            boardLayer.frame = backdrop.bounds
            CATransaction.commit()
        }
    }

    private lazy var contentLeading = content.leadingAnchor.constraint(equalTo: view.leadingAnchor)
    private lazy var contentTrailing = content.trailingAnchor.constraint(equalTo: view.trailingAnchor)

    /// The safe area's side insets only on its side (KeyMetrics.sideInsets).
    /// On the iPhone Duo iOS hosts the keyboard in a window 7pt narrower
    /// than the screen on each side (452 of 466pt), while Apple's own keys
    /// run edge to edge: there the keys are laid out across the screen's
    /// width, reaching past the window, so each sits where Apple's does and
    /// only the outer half point of q and p falls outside it (27.2 sim,
    /// 2026-12-13).
    private func sideInsets() {
        let sideways = traitCollection.verticalSizeClass == .compact
        let insets = KeyMetrics.sideInsets(safeArea: view.safeAreaInsets, sideways: sideways)
        var left = insets.left, right = insets.right
        if !sideways, traitCollection.userInterfaceIdiom == .phone, let window = view.window {
            let bleed = KeyMetrics.screenBleed(screenWidth: window.screen.bounds.width,
                                               windowWidth: window.bounds.width)
            if bleed > 0 {
                left = -bleed
                right = -bleed
                view.clipsToBounds = false
            }
        }
        if contentLeading.constant != left { contentLeading.constant = left }
        if contentTrailing.constant != -right { contentTrailing.constant = -right }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sideInsets()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        sideInsets()
    }

    private func build() {
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            // Edge to edge, like Apple's keys; on its side an iPhone's corners
            // and Dynamic Island would cover the outermost keys, so there the
            // safe area's side insets come back (sideInsets()). The iPhone
            // Duo reports side insets upright too, and Apple's keys ignore
            // them (27.2 sim, 2026-12-13).
            contentLeading,
            contentTrailing,
            // Bottom-anchored; the top edge floats — dead space stays clear.
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // No board of our own: iOS draws the keyboard sheet behind every
        // third-party keyboard and its margins cannot be painted, so a board
        // inside it only shows up as a second, mismatched band. The keys sit
        // on the system's sheet, in every theme (see Glass: keys on the sheet).
        backdrop = UIView()
        backdrop.backgroundColor = forcedSheet ?? .clear
        backdrop.isUserInteractionEnabled = false
        backdrop.frame = content.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.addSubview(backdrop)

        toolbar.delegate = self
        content.addSubview(toolbar)

        keyboardView.delegate = self
        keyboardView.clipsToBounds = false
        content.addSubview(keyboardView)
        applyBoardPaint()
    }

    // MARK: Surface layout

    /// Panels sit in the key area: the strip stays put and the keys are
    /// covered, so the keyboard never changes height (website behaviour).
    private func panelRect(_ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: 0, y: Glass.toolbarHeight, width: w,
               height: max(0, h - Glass.toolbarHeight))
    }

    /// Strip contents while a panel is open: icon + name, close on the left.
    private func panelHeader() -> (String?, String?) {
        switch surface {
        case .shell:
            let title = shell?.headerTitle ?? "Glyf"
            // A sponsor's panel wears its mark (Toolbar reads "sponsor:…").
            if let id = shell?.screenId, SponsorMenu.Sponsor(screenId: id) != nil { return (id, title) }
            return (title == "Glyf" ? "square.grid.2x2" : nil, title)
        // (The g menu keeps the tools on the strip: see keepTools below.)
        case .emoji where emoji?.searchActive != true: return ("face.smiling", "Emoji")
        case .act: return ("sparkles", "Glyf")
        case .games: return ("gamecontroller", "Games")
        case .calculator: return ("plus.forwardslash.minus", "Calculator")
        case .upi: return ("indianrupeesign.circle", "Pay with UPI")
        case .locked: return ("lock.fill", "Plus")
        case .pay where pay?.editingAmount != true:
            return ("dollarsign.circle", pay?.headerTitle ?? "Pay")
        // The trade's name stays up while a value is typed: the strip's
        // words are for the chat, not for a price.
        case .trade: return (trade?.headerIcon ?? "arrow.triangle.2.circlepath", trade?.headerTitle ?? "Trade")
        case .pot: return (pot?.headerIcon, pot?.headerTitle ?? "Group pot")
        case .market: return ("chart.xyaxis.line", market?.headerTitle ?? "Chart")
        case .connector where connector?.searchActive != true: return ("calendar", "Calendar")
        default: return (nil, nil)
        }
    }

    /// The model's read on what is being typed, and the work in flight.
    private var suggestTask: URLSessionDataTask?
    private var suggestWork: DispatchWorkItem?

    /// Suggestions and the smart strip are recomputed once typing settles,
    /// never inside the keystroke itself. At speed the old way put the
    /// engine, two dozen regexes and a strip rebuild between one finger
    /// going down and the next — long enough to lose the tap. Every key
    /// schedules this instead, so a burst collapses into a single pass.
    private var candidatesWork: DispatchWorkItem?
    /// When the settings file was last stat'ed (textDidChange throttles it).
    private var lastSettingsCheck: CFTimeInterval = 0
    /// Slices of the last suggestion pass, for Perf.
    private var tChip: Double = 0
    private var tEngine: Double = 0
    private var tStrip: Double = 0
    /// The clipboard offer, and when it was last worked out.
    private var lastClipProbe: CFTimeInterval = 0
    private var cachedPaste: String?

    /// Whether to offer what was copied. Measured at 14-20ms a call: the
    /// probe is a cross-process read of UIPasteboard plus two App Group
    /// files, and it used to run on every keystroke with an empty field.
    /// Nobody's clipboard changes while they are typing, so it is worked
    /// out once a second and remembered in between.
    private func pasteOffer(tailEmpty: Bool) -> String? {
        guard hasFullAccess, tailEmpty else { return nil }
        let now = CACurrentMediaTime()
        guard now - lastClipProbe > 1.0 else { return cachedPaste }
        lastClipProbe = now
        // History only knows a copy once it has been read; a newer one shows
        // as an offer instead of the older text.
        // Until the new copy is in history, history's first is the copy
        // before it: offering that pasted stale text ("Your code is…" when
        // "See you at noon." was on the clipboard, 2026-10-14).
        let unread = ClipboardStore.pasteboardHasNewContent()
        if unread { nameTheCopy() }
        cachedPaste = ClipContext.isFresh(within: StripPolicy.pasteFresh)
            // A sensitive copy isn't shown in the strip: the placeholder pastes it.
            ? ((unread ? nil : ClipboardStore.load().first.flatMap { $0.sensitive == true ? nil : $0.text })
                ?? "Tap to paste what you copied")
            : nil
        return cachedPaste
    }

    /// Which copy we have already asked iOS to name, so a chip that cannot be
    /// named is not re-asked on every probe.
    private var namedCopy = -1

    /// Puts the new copy into history so the chip can show the WORDS rather
    /// than an offer to paste something unnamed.
    ///
    /// Does nothing at all unless "Capture everything you copy" is on. There
    /// is no quiet way in: `detectValues` names a link or a number, but
    /// handing over the value IS a read and iOS raises "Allow Paste?" for it
    /// exactly as it does for the whole string. Only `detectPatterns`, which
    /// answers with types and no values, stays silent, and a type is not
    /// something a chip can show. So the offer to Paste is the default route
    /// — the tap is the permission — and this is the opt-in one.
    private func nameTheCopy() {
        let cc = UIPasteboard.general.changeCount
        guard namedCopy != cc else { return }
        namedCopy = cc
        ClipboardStore.captureNewCopy { [weak self] added in
            guard added, let self else { return }
            self.cachedPaste = nil
            self.lastClipProbe = 0
            self.updateCandidates()
        }
    }

    private func scheduleCandidates() {
        lastEditAt = CACurrentMediaTime()
        chipRecheck?.cancel()
        chipRecheck = nil
        candidatesWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.candidatesWork = nil
            if self.showGlideStrip() { return }
            self.updateCandidates()
        }
        candidatesWork = work
        // Short enough to feel immediate when the fingers stop, long enough
        // that a fast run of keys only pays for it once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: work)
    }
    private var suggestedFor = ""
    /// Which chip may show and when, and what a ✕ or typing past one means
    /// for the next (docs/STRIP-POLICY.md; Arpit, 2026-11-04: "when the user
    /// crosses it, it comes again and again ... it should not be irritating
    /// and it should be useful at the same time").
    private var stripPolicy = StripPolicy()
    /// When the text last changed (a key, a commit, the host).
    private var lastEditAt: CFTimeInterval = 0
    /// A chip waiting for the fingers to stop.
    private var chipRecheck: DispatchWorkItem?
    /// A mail that landed at the temp address, and when: offered in the
    /// strip until it is used, put away or five minutes old (a code goes
    /// stale), and never again (each mail's chip shows once).
    private var mailChip: (chip: Smart.Chip, at: Date)?
    private var suggestedChip: Smart.Chip?
    /// What Glyf itself just wrote into the field (a rewrite, an answer).
    /// Offering to tidy that up would be asking about its own work.
    private var glyfWrote = ""

    /// The tool being dragged onto or around the strip, and its ghost.
    private var draggingToolId: String?
    private var dragGhost: UIImageView?

    /// The g menu itself is open (its root grid), so the strip keeps showing
    /// the tools — that is the thing a tile gets dragged onto.
    private var shellAtMenu: Bool {
        surface == .shell && shell?.canGoBack == false
    }

    private var lastPanelTitle: String??

    private func layoutSurfaces() {
        defer { applyTourHint() }
        let w = content.bounds.width
        let h = content.bounds.height
        let header = panelHeader()
        if lastPanelTitle != .some(header.1) {
            lastPanelTitle = .some(header.1)
            toolbar.showPanelHeader(icon: header.0, title: header.1,
                                    canGoBack: shell?.canGoBack == true,
                                    keepTools: shellAtMenu)
        }
        let showVoice = surface == .none && voicePanel != nil
        // The panel stands in for the strip and the keys, which stay laid
        // out exactly where they are (same frames, same height) and fade.
        let voiceUp = showVoice && voicePanel?.isUp == true
        let showHUD = surface == .none && hudActive && !voiceUp
        hud?.isHidden = !showHUD
        voicePanel?.isHidden = !showVoice
        toolbar.alpha = voiceUp ? 0 : 1
        switch surface {
        case .none:
            let y: CGFloat = 0
            if showHUD {
                ensureHUD().frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            }
            if showVoice, let panel = voicePanel {
                panel.frame = CGRect(x: 0, y: 0, width: w, height: h)
                content.bringSubviewToFront(panel)
            }
            toolbar.isHidden = showHUD
            toolbar.frame = CGRect(x: 0, y: y, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = false
            keyboardView.alpha = voiceUp ? 0 : 1
            keyboardView.frame = CGRect(x: 0, y: y + Glass.toolbarHeight, width: w,
                                        height: max(0, h - y - Glass.toolbarHeight))
            tonesPopup?.frame = keyboardView.frame
        case .emoji:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            if emoji?.searchActive == true {
                // Strip + letter keys (Apple's emoji-search behavior). The
                // strip stands in for the toolbar, as on Apple's.
                toolbar.isHidden = true
                keyboardView.isHidden = false
                emoji?.frame = CGRect(x: 0, y: 0, width: w,
                                      height: EmojiBoard.searchStripHeight)
                let keysY = EmojiBoard.searchStripHeight
                keyboardView.frame = CGRect(x: 0, y: keysY, width: w,
                                            height: max(0, h - keysY))
            } else {
                // The board is the whole keyboard, search field where the
                // strip was, the way Apple's emoji keyboard is.
                toolbar.isHidden = true
                keyboardView.isHidden = true
                emoji?.frame = CGRect(x: 0, y: 0, width: w, height: h)
            }
        case .shell:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = true
            shell?.frame = panelRect(w, h)
        case .connector where calendarView?.editingTitle == true:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = false
            calendarView?.frame = CGRect(x: 0, y: Glass.toolbarHeight, width: w,
                                         height: EventComposer.editStripHeight)
            let keysY = Glass.toolbarHeight + EventComposer.editStripHeight
            keyboardView.frame = CGRect(x: 0, y: keysY, width: w, height: max(0, h - keysY))
        case .pay where pay?.editingAmount == true:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = false
            pay?.frame = CGRect(x: 0, y: Glass.toolbarHeight, width: w,
                                height: PaySurface.editStripHeight)
            let payKeysY = Glass.toolbarHeight + PaySurface.editStripHeight
            keyboardView.frame = CGRect(x: 0, y: payKeysY, width: w, height: max(0, h - payKeysY))
        case .pay:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = true
            pay?.frame = panelRect(w, h)
        case .upi where upi?.editStripHeight != nil:
            let stripH = upi?.editStripHeight ?? 0
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = false
            upi?.frame = CGRect(x: 0, y: Glass.toolbarHeight, width: w, height: stripH)
            let upiKeysY = Glass.toolbarHeight + stripH
            keyboardView.frame = CGRect(x: 0, y: upiKeysY, width: w, height: max(0, h - upiKeysY))
        case .upi:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = true
            upi?.frame = panelRect(w, h)
        case .trade where trade?.editStripHeight != nil:
            let stripH = trade?.editStripHeight ?? 0
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = false
            trade?.frame = CGRect(x: 0, y: Glass.toolbarHeight, width: w, height: stripH)
            let tradeKeysY = Glass.toolbarHeight + stripH
            keyboardView.frame = CGRect(x: 0, y: tradeKeysY, width: w, height: max(0, h - tradeKeysY))
        case .trade:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = true
            trade?.frame = panelRect(w, h)
        case .pot where pot?.editStripHeight != nil:
            let stripH = pot?.editStripHeight ?? 0
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = false
            pot?.frame = CGRect(x: 0, y: Glass.toolbarHeight, width: w, height: stripH)
            let potKeysY = Glass.toolbarHeight + stripH
            keyboardView.frame = CGRect(x: 0, y: potKeysY, width: w, height: max(0, h - potKeysY))
        case .pot:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = true
            pot?.frame = panelRect(w, h)
        case .market:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = true
            market?.frame = panelRect(w, h)
        case .connector:
            toolbar.isHidden = connector?.searchActive == true
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            if connector?.searchActive == true {
                keyboardView.isHidden = false
                connector?.frame = CGRect(x: 0, y: 0, width: w,
                                          height: ConnectorSurface.searchStripHeight)
                keyboardView.frame = CGRect(
                    x: 0, y: ConnectorSurface.searchStripHeight, width: w,
                    height: max(0, h - ConnectorSurface.searchStripHeight))
            } else {
                keyboardView.isHidden = true
                connector?.frame = panelRect(w, h)
                calendarView?.frame = panelRect(w, h)
            }
        case .noteEdit:
            toolbar.isHidden = true
            keyboardView.isHidden = false
            noteEdit?.frame = CGRect(x: 0, y: 0, width: w,
                                     height: NoteEditSurface.stripHeight)
            keyboardView.frame = CGRect(x: 0, y: NoteEditSurface.stripHeight,
                                        width: w,
                                        height: max(0, h - NoteEditSurface.stripHeight))
        case .search:
            // Search is the one surface that takes over the strip as well:
            // its own tabs and query field ARE the strip (website 6.1).
            toolbar.isHidden = true
            if let sv = search {
                if sv.expandedForResults {
                    keyboardView.isHidden = true
                    sv.frame = CGRect(x: 0, y: 0, width: w, height: h)
                } else {
                    // Collapsed and landing differ only in how much room the
                    // strip takes; the keys stay visible in both, so you can
                    // start typing straight over a suggestion.
                    keyboardView.isHidden = false
                    let stripH = sv.stripHeight
                    sv.frame = CGRect(x: 0, y: 0, width: w, height: stripH)
                    keyboardView.frame = CGRect(x: 0, y: stripH, width: w,
                                                height: max(0, h - stripH))
                }
            }
        case .translate:
            toolbar.isHidden = true
            if let tp = translatePanel {
                if tp.picking != nil {
                    keyboardView.isHidden = true
                    tp.frame = CGRect(x: 0, y: 0, width: w, height: h)
                } else {
                    keyboardView.isHidden = false
                    let stripH = TranslatePanel.stripHeight
                    tp.frame = CGRect(x: 0, y: 0, width: w, height: stripH)
                    keyboardView.frame = CGRect(x: 0, y: stripH, width: w, height: max(0, h - stripH))
                }
            }
        case .shorten:
            toolbar.isHidden = true
            keyboardView.isHidden = false
            let stripH = ShortenPanel.stripHeight
            shortenPanel?.frame = CGRect(x: 0, y: 0, width: w, height: stripH)
            keyboardView.frame = CGRect(x: 0, y: stripH, width: w, height: max(0, h - stripH))
        case .act:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = true
            act?.frame = panelRect(w, h)
        case .games, .calculator, .locked:
            toolbar.isHidden = false
            toolbar.frame = CGRect(x: 0, y: 0, width: w, height: Glass.toolbarHeight)
            keyboardView.isHidden = true
            games?.frame = panelRect(w, h)
            calculator?.frame = panelRect(w, h)
            locked?.frame = panelRect(w, h)
        case .clipboard:
            // Gboard's clipboard owns the whole keyboard, strip included.
            toolbar.isHidden = true
            keyboardView.isHidden = true
            clipboardPanel?.frame = CGRect(x: 0, y: 0, width: w, height: h)
        case .bar:
            // The bar is the strip (and its chips row); the keys type into it.
            toolbar.isHidden = true
            keyboardView.isHidden = false
            if let bar {
                let barH = Glass.toolbarHeight + bar.extraHeight
                bar.frame = CGRect(x: 0, y: 0, width: w, height: barH)
                keyboardView.frame = CGRect(x: 0, y: barH, width: w,
                                            height: max(0, h - barH))
            }
        }
    }

    private func applySurfaceLayout(animated: Bool) {
        heightConstraint?.constant = totalHeight
        viewHeightConstraint?.constant = totalHeight
        (view as? PassThroughRoot)?.contentHeight = totalHeight
        let work = {
            self.layoutSurfaces()
            // Entrances fade in inside the same spring; the growing height
            // provides the rise itself.
            for overlay in [self.shell, self.bar, self.emoji, self.connector,
                            self.search, self.translatePanel, self.shortenPanel, self.noteEdit, self.hud, self.calendarView,
                            self.tonesPopup, self.act, self.clipStrip,
                            self.clipboardPanel, self.games, self.pay, self.trade, self.pot, self.market,
                            self.calculator, self.locked, self.upi] as [UIView?] {
                overlay?.alpha = 1
            }
            self.view.layoutIfNeeded()
        }
        if animated && !Glass.reduceMotion {
            // One soft spring for every surface change — nothing snaps
            // (§5.2), but QUICK: Apple's surface moves land in ~0.3s.
            let spring = UIViewPropertyAnimator(duration: 0.30, dampingRatio: 0.9,
                                                animations: work)
            spring.startAnimation()
        } else {
            work()
        }
    }

    /// Prepares a freshly-added overlay to rise into place (§5.3: surfaces
    /// RISE, they don't pop) — the spring fades it in while the keyboard
    /// height grows underneath it.
    private func prepareEntrance(_ v: UIView, animated: Bool) {
        guard animated, !Glass.reduceMotion else { return }
        v.alpha = 0
    }

    private func setSurface(_ new: Surface, animated: Bool = true) {
        guard surface != new else { return }
        dismissTonesPopup()
        // Tear down the old overlay — pop = discard data (§6.3).
        switch surface {
        case .shell:
            shell?.removeFromSuperview(); shell = nil
            TempMailWatcher.shared.panelOpen = false
        case .bar: bar?.removeFromSuperview(); bar = nil
        case .emoji: emoji?.removeFromSuperview(); emoji = nil
        case .connector:
            connector?.removeFromSuperview(); connector = nil
            calendarView?.removeFromSuperview(); calendarView = nil
        case .search: search?.cancelWork(); search?.removeFromSuperview(); search = nil
        case .translate: translatePanel?.removeFromSuperview(); translatePanel = nil
        case .shorten:
            shortenPanel?.removeFromSuperview(); shortenPanel = nil
            keyboardView.context = KeyboardContext(keyboardType: textDocumentProxy.keyboardType)
            keyboardView.setMode(.letters)
        case .noteEdit:
            // A phone number was typed on the digits: the letters come back.
            if noteEdit?.wantsDigits == true { keyboardView.setMode(.letters) }
            // An email or a link had its own keys: the field's come back.
            if noteEdit?.keysContext != nil { keyboardView.context = KeyboardContext(keyboardType: textDocumentProxy.keyboardType) }
            noteEdit?.removeFromSuperview(); noteEdit = nil
        case .act:
            actTask?.cancel(); actTask = nil
            act?.removeFromSuperview(); act = nil
        case .clipboard: clipboardPanel?.removeFromSuperview(); clipboardPanel = nil
        case .games: games?.stop(); games?.removeFromSuperview(); games = nil
        case .calculator: calculator?.removeFromSuperview(); calculator = nil
        case .upi:
            upi?.removeFromSuperview(); upi = nil
            keyboardView.context = KeyboardContext(keyboardType: textDocumentProxy.keyboardType)
            keyboardView.setMode(.letters)
        case .locked: locked?.removeFromSuperview(); locked = nil
        case .pay:
            pay?.removeFromSuperview(); pay = nil
            // Closed mid-amount: the field's own keys again, not the pad.
            keyboardView.context = KeyboardContext(keyboardType: textDocumentProxy.keyboardType)
            keyboardView.setMode(.letters)
        case .pot:
            pot?.removeFromSuperview(); pot = nil
            keyboardView.context = KeyboardContext(keyboardType: textDocumentProxy.keyboardType)
            keyboardView.setMode(.letters)
        case .market:
            market?.removeFromSuperview(); market = nil
        case .trade:
            trade?.removeFromSuperview(); trade = nil
            // Closed mid-value: the field's own keys again, not the pad.
            keyboardView.context = KeyboardContext(keyboardType: textDocumentProxy.keyboardType)
            keyboardView.setMode(.letters)
        case .none: break
        }
        inlineTarget = nil
        surface = new
        // A typed tool's box names its own return (Gboard: Search, Translate).
        keyboardView.returnFace = new == .search || new == .shorten
            ? Self.returnFace(for: new == .search ? .search : .go)
            : new == .translate ? Self.returnFace(for: .done)
            : new == .bar ? Self.returnFace(for: .send)
            : Self.returnFace(for: textDocumentProxy.returnKeyType)
        // A suggestion is about the sentence in the field; once a panel is
        // open it is about something else, so it leaves the strip.
        if new != .none { toolbar.showSmart(nil) }
        switch new {
        case .shell:
            // What a sponsor's panel offers to carry out: a trade typed.
            GlyfShell.sponsorTyped = beforeContext ?? ""
            let s = GlyfShell()
            s.delegate = self
            content.addSubview(s)
            prepareEntrance(s, animated: animated)
            shell = s
        case .bar:
            let b = GlyfBar()
            b.delegate = self
            content.addSubview(b)
            prepareEntrance(b, animated: animated)
            bar = b
        case .emoji:
            let e = EmojiBoard()
            e.delegate = self
            content.addSubview(e)
            prepareEntrance(e, animated: animated)
            emoji = e
            MemoryLogger.logSurface("emoji")
        case .clipboard:
            let c = ClipboardPanel()
            c.delegate = self
            c.pasteTarget = self
            content.addSubview(c)
            prepareEntrance(c, animated: animated)
            clipboardPanel = c
            MemoryLogger.logSurface("clipboard")
        case .connector(let id) where id == "calendar" || id == "mockcal":
            // The tour's investor chat plays on a practice day: nothing it
            // adds reaches a real calendar.
            let c = CalendarSurface(hasFullAccess: hasFullAccess,
                                    practice: tourStep?.hasPrefix("investor:") == true)
            c.delegate = self
            content.addSubview(c)
            prepareEntrance(c, animated: animated)
            calendarView = c
        case .connector(let id):
            let c = ConnectorSurface(connectorId: id)
            c.delegate = self
            content.addSubview(c)
            prepareEntrance(c, animated: animated)
            connector = c
        case .search:
            let sv = SearchSurface(hasFullAccess: hasFullAccess)
            sv.delegate = self
            content.addSubview(sv)
            prepareEntrance(sv, animated: animated)
            search = sv
            inlineTarget = sv.queryEditor
            sv.queryEditor.isActive = true
            searchHostContext = hostContextKey
            // A search starts in lowercase, as Apple's and Gboard's do,
            // whatever capital the message field was about to get.
            keyboardView.syncAutoShift(wantsCapital: false)
            // Open on recents + trending rather than an empty box (Gboard).
            sv.presentLanding()
        case .translate:
            let t = TranslatePanel()
            t.delegate = self
            content.addSubview(t)
            prepareEntrance(t, animated: animated)
            translatePanel = t
            t.activate()
            MemoryLogger.logSurface("translate")
        case .shorten:
            let sp = ShortenPanel(pasteTarget: self, prefill: pendingShortenLink)
            pendingShortenLink = nil
            sp.delegate = self
            content.addSubview(sp)
            prepareEntrance(sp, animated: animated)
            shortenPanel = sp
            keyboardView.context = KeyboardContext(keyboardType: .URL)
            sp.activate()
            keyboardView.syncAutoShift(wantsCapital: false)
            MemoryLogger.logSurface("shorten")
        case .noteEdit:
            let n = NoteEditSurface(edit: pendingEdit ?? .note(id: nil, text: ""))
            pendingEdit = nil
            n.delegate = self
            content.addSubview(n)
            prepareEntrance(n, animated: animated)
            noteEdit = n
            if n.wantsDigits { keyboardView.setMode(.symbols1) }
            if let keys = n.keysContext { keyboardView.context = keys }
            n.activate(n.activeEditor)
        case .act:
            let a = ActSurface()
            a.delegate = self
            content.addSubview(a)
            prepareEntrance(a, animated: animated)
            act = a
        case .games:
            let g = GamesSurface()
            content.addSubview(g)
            prepareEntrance(g, animated: animated)
            games = g
            MemoryLogger.logSurface("games")
        case .calculator:
            let c = CalculatorSurface()
            c.onInsert = { [weak self] text in
                guard let self else { return }
                let before = self.beforeContext ?? ""
                let spaced = (before.isEmpty || before.last?.isWhitespace == true ? "" : " ") + text
                self.hostInsert(spaced)
                self.setSurface(.none)
                self.updateCandidates()
            }
            content.addSubview(c)
            prepareEntrance(c, animated: animated)
            calculator = c
            MemoryLogger.logSurface("calculator")
        case .upi:
            let u = UpiPaySurface(prefill: pendingUpi)
            pendingUpi = nil
            u.delegate = self
            content.addSubview(u)
            prepareEntrance(u, animated: animated)
            upi = u
            MemoryLogger.logSurface("upi")
        case .locked(let feature):
            let l = LockedSurface(feature: feature)
            l.onClose = { [weak self] in self?.setSurface(.none) }
            l.onSeePlans = { [weak self] in
                self?.setSurface(.none)
                self?.openApp(path: "paywall")
            }
            content.addSubview(l)
            prepareEntrance(l, animated: animated)
            locked = l
        case .pay:
            let p = PaySurface(intent: pendingPay ?? .send(to: nil, amount: nil, token: nil), payWith: pendingPayWith)
            pendingPay = nil
            pendingPayWith = nil
            p.delegate = self
            content.addSubview(p)
            prepareEntrance(p, animated: animated)
            pay = p
            MemoryLogger.logSurface("pay")
        case .trade:
            guard let intent = pendingTrade else { break }
            pendingTrade = nil
            let t = TradeSurface(intent: intent)
            t.delegate = self
            content.addSubview(t)
            prepareEntrance(t, animated: animated)
            trade = t
            MemoryLogger.logSurface("trade")
        case .pot:
            guard let p = pendingPot else { break }
            pendingPot = nil
            let s = PotSurface(ask: p.ask, dao: p.dao)
            s.delegate = self
            content.addSubview(s)
            prepareEntrance(s, animated: animated)
            pot = s
            MemoryLogger.logSurface("pot")
        case .market:
            guard let m = pendingMarket else { break }
            pendingMarket = nil
            let s = MarketSurface(mint: m.mint, symbol: m.symbol, price: m.price)
            s.delegate = self
            content.addSubview(s)
            prepareEntrance(s, animated: animated)
            market = s
            MemoryLogger.logSurface("market")
        case .none:
            break
        }
        applySurfaceLayout(animated: animated)
    }

    // MARK: Translation HUD (§6.13 T)

    private func ensureHUD() -> TranslationHUD {
        if let hud { return hud }
        let h = TranslationHUD()
        h.delegate = self
        content.addSubview(h)
        hud = h
        return h
    }

    /// Word-commit hook: hand the current draft to the HUD (debounced there).
    private func notifyHUD() {
        guard surface == .none, hudActive else { return }
        let before = beforeContext ?? ""
        ensureHUD().draftChanged(before)
    }

    // MARK: Tones popup (§6.13 R)

    /// A payment finished while the keyboard was away (the app wrote how
    /// it went into shared settings): said once, back in the chat.
    private func showPayOutcomeIfFresh() {
        _ = SettingsStore.reloadIfChanged()
        guard let raw = SettingsStore.current.walletOutcome, !raw.isEmpty else { return }
        SettingsStore.update { $0.walletOutcome = nil }
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = obj["title"] as? String else { return }
        let at = obj["at"] as? Double ?? 0
        guard Date().timeIntervalSince1970 - at < 5 * 60 else { return }
        let detail = obj["detail"] as? String
        KeyboardToast.show(in: content, text: detail.map { "\(title) · \($0)" } ?? title)
    }

    private func showTonesPopup() {
        guard surface == .none, !isSecureField else { return }
        dismissTonesPopup()
        let p = TonesPopup()
        p.delegate = self
        p.frame = keyboardView.frame
        p.autoresizingMask = [.flexibleWidth]
        content.addSubview(p)
        tonesPopup = p
        if !Glass.reduceMotion {
            p.alpha = 0
            p.transform = CGAffineTransform(scaleX: 0.97, y: 0.97)
            UIViewPropertyAnimator(duration: 0.3, dampingRatio: 0.9) {
                p.alpha = 1
                p.transform = .identity
            }.startAnimation()
        }
    }

    private func dismissTonesPopup() {
        tonesPopup?.removeFromSuperview()
        tonesPopup = nil
    }

    // MARK: Text context

    private var isSecureField: Bool {
        textDocumentProxy.isSecureTextEntry ?? false
    }

    // MARK: The host round trip

    /// `documentContextBeforeInput` reaches across into the host app. On a
    /// phone that crossing is the most expensive thing a keystroke does — and
    /// it is invisible on the simulator, where the host is in the same
    /// process and the same read costs 0.0ms. A single keystroke used to make
    /// that crossing a dozen times over, once per place that wanted to know
    /// what came before the caret.
    ///
    /// Within one event the answer cannot change, so it is read once and kept
    /// until the document actually moves. Every edit we make goes through
    /// `hostInsert`/`hostDelete`/`hostAdjust`, and anything the HOST changes
    /// arrives as textDidChange or selectionDidChange — all of which drop it.
    private var cachedBefore: String??

    var beforeContext: String? {
        if let cachedBefore { return cachedBefore }
        let value = textDocumentProxy.documentContextBeforeInput
        cachedBefore = .some(value)
        Perf.countHostRead()
        return value
    }

    /// Forgets the cached context. Cheap, and the safe thing to do whenever
    /// there is any doubt — a stale answer here edits the wrong text.
    func forgetBefore() { cachedBefore = nil }

    /// When the keyboard itself last wrote to or moved in the host field, so
    /// a caret move it caused isn't taken for the person tapping the field.
    private var lastHostWrite: CFTimeInterval = 0
    /// The chat's text around the caret when Search opened (or after its own
    /// paste): a different one later means the person tapped the chat.
    private var searchHostContext: String?

    private var hostContextKey: String {
        (textDocumentProxy.documentContextBeforeInput ?? "") + "\u{0}" + (textDocumentProxy.documentContextAfterInput ?? "")
    }

    /// Back to the letters when the person tapped the chat while Search is
    /// open. iOS often reports that as "text changed" rather than "selection
    /// changed", so both ask here.
    private func leaveSearchIfChatTapped() {
        guard surface == .search else { return }
        let sinceOwn = CACurrentMediaTime() - lastHostWrite
        guard HostTap.leavesSearch(sinceOwnWrite: sinceOwn) else {
            searchHostContext = hostContextKey
            return
        }
        if let before = searchHostContext, before != hostContextKey { searchClosed() }
    }

    func hostInsert(_ text: String) {
        lastHostWrite = CACurrentMediaTime()
        textDocumentProxy.insertText(text)
        forgetBefore()
    }

    func hostDelete() {
        lastHostWrite = CACurrentMediaTime()
        textDocumentProxy.deleteBackward()
        forgetBefore()
    }

    func hostAdjust(byCharacterOffset offset: Int) {
        lastHostWrite = CACurrentMediaTime()
        textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
        forgetBefore()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        forgetBefore()
        // Tapping the chat's own text box while Search is open means "back
        // to typing": the keys go back to the message (Arpit, 16 Dec: only
        // the ✕ closed it and people felt stuck).
        leaveSearchIfChatTapped()
    }

    override func selectionWillChange(_ textInput: UITextInput?) {
        super.selectionWillChange(textInput)
        forgetBefore()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        let t0 = Perf.mark()
        forgetBefore() // the document moved — whoever moved it
        leaveSearchIfChatTapped()
        Perf.reportHostReads()
        // The app may have changed settings while we are up (its tour does),
        // but that is a stat of a file on disk and this runs on EVERY
        // keystroke — a few times a second is as often as it can matter.
        if CACurrentMediaTime() - lastSettingsCheck > 0.5 {
            lastSettingsCheck = CACurrentMediaTime()
            SettingsStore.reloadIfChanged() // settingsChanged() does the rest
        }
        // Field flavor can change per focus (email → number pad → text).
        keyboardView.context = fieldContext
        adoptFieldTraits(fresh: false)
        syncAutoShift()
        // Scheduled, not immediate: this fires after our own insert too, so
        // running the engine and the strip here undid the coalescing that
        // kbInsert was careful to do.
        scheduleCandidates()
        Perf.say("textDidChange=\(Perf.ms(t0))ms")
        // Secure-field entry/exit changes whether the HUD may show (§11.9).
        if surface == .none, heightConstraint?.constant != totalHeight {
            applySurfaceLayout(animated: false)
        }
        notifyHUD()
        // Fires when the REAL input session (re)attaches — retry delivery.
        deliverPendingResult()
        applyTourHint()
    }

    // MARK: Tour coach

    /// The website's coach, on the real keyboard: while the app's tour waits
    /// on a step, a pulsing ring around the one thing to tap and a label
    /// saying what to do with it (TourCoach decides both).
    private var tourRing: CAShapeLayer?
    private var tourLabel: TourLabelView?
    private var tourTimer: Timer?
    private var tourTyping = false
    /// What the keyboard already typed for the tour, so it types it once.
    private var tourTyped: String?
    /// The step during which the calendar was open (the investor's day).
    private var tourCalendarSeen: String?

    private var tourCopied: Bool {
        (SettingsStore.current.tourCopiedAt ?? 0) > (Date().timeIntervalSince1970 - 10 * 60) * 1000
    }

    private var tourStep: String? {
        let s = SettingsStore.current
        let fresh = (s.tourHintAt ?? 0) > (Date().timeIntervalSince1970 - 15 * 60) * 1000
        return fresh ? s.tourStep : nil
    }

    /// The app moves the tour along without touching the text, so the
    /// keyboard looks again a few times a second while it is up.
    private func startTourWatch() {
        tourTimer?.invalidate()
        // A few times a second while a tour is coaching; otherwise only
        // often enough to notice one starting. Each tick is a stat of the
        // settings file, and the idle keyboard used to do it 13 times a
        // second across the App Group.
        let interval: TimeInterval = tourStep != nil ? 0.4 : 2.0
        tourTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.applyTourHint()
            let wanted: TimeInterval = self.tourStep != nil ? 0.4 : 2.0
            if self.tourTimer?.timeInterval != wanted { self.startTourWatch() }
        }
    }

    private func stopTourWatch() {
        tourTimer?.invalidate()
        tourTimer = nil
        clearTourCoach()
    }

    /// The step (and copy) the strip was last arranged for.
    private var coachedStep: String?

    private func applyTourHint() {
        SettingsStore.reloadIfChanged()
        let arranged = tourStep.map { "\($0)|\(tourCopied)" }
        if didBuild, arranged != coachedStep {
            // A new chat in the tour starts clean: a panel the previous one
            // left open (its search results, say) would sit over the keys.
            let chat = tourStep?.split(separator: ":").first.map(String.init)
            let previous = coachedStep?.split(separator: ":").first.map(String.init)
            if let chat, let previous, chat != previous, surface != .none {
                setSurface(.none)
                applySurfaceLayout(animated: true)
            }
            // A new step, or the address just copied, changes which chips
            // the strip may show. The copy is looked at NOW, not when the
            // pasteboard probe's throttle next allows it: the tour's Pay chip
            // used to wait for the next keystroke.
            coachedStep = arranged
            lastClipProbe = 0
            cachedPaste = nil
            updateCandidates()
            return
        }
        guard didBuild, let step = tourStep else {
            clearTourCoach()
            return
        }
        var state = tourState(step: step)
        // The investor's day was looked at: the plan can be typed after.
        if case .calendar = state.panel, tourCalendarSeen != step {
            tourCalendarSeen = step
            state.calendarSeen = true
        }
        tourAutotype(state)
        guard let coach = TourCoach.coach(state), let rect = coachRect(coach.target) else {
            clearTourCoach()
            return
        }
        showTourCoach(rect: rect, label: coach.label)
    }

    private func tourState(step: String) -> TourCoach.State {
        let before = beforeContext ?? ""
        let after = textDocumentProxy.documentContextAfterInput ?? ""
        var state = TourCoach.State(step: step, text: before + after)
        state.panel = coachPanel()
        state.chip = toolbar.smartFrame == nil ? nil : toolbar.smartChip
        state.suggestions = toolbar.showingCandidates ? toolbar.suggestions.map(\.text) : []
        state.fields = VaultStore.shared.load().fields
        let bindings = SettingsStore.current.bindings.sorted { $0.key < $1.key }
        state.vaultKey = bindings.first { $0.value == "surface:vault" }?.key
        state.translateKey = bindings.first { $0.value == "surface:translate-hud" }?.key
        state.calendarKey = bindings.first { $0.value == "connector:calendar" }?.key
        state.calendarSeen = tourCalendarSeen == step
        state.stripTools = Set(["search", "vault", "translate"].filter { findCoachView("toolbar:\($0)") != nil })
        state.copied = tourCopied
        return state
    }

    private func coachPanel() -> TourCoach.Panel {
        switch surface {
        case .none:
            if tonesPopup != nil { return .tones }
            if hudActive, let hud, !hud.isHidden {
                return .translate(ready: hud.ready, target: hud.targetLanguage)
            }
            return .none
        case .search:
            guard let sv = search else { return .other(close: "search:close") }
            return .search(tab: sv.tab.rawValue.lowercased(), view: sv.coachView,
                           query: sv.queryEditor.text)
        case .shell:
            switch shell?.screenId {
            case "vault": return .vault
            case "root": return .menu
            default: return .other(close: "toolbar:close|shell:close")
            }
        case .act:
            return .act(working: act?.isWorking ?? true, options: act?.hasOptions ?? false)
        case .clipboard:
            return .other(close: "clip:back")
        case .emoji:
            return .other(close: emoji?.searchActive == true ? "emoji:close" : "emoji:abc|emoji:letters")
        case .connector:
            if let c = calendarView { return .calendar(composing: c.composing) }
            return .other(close: "toolbar:close|connector:close")
        case .games, .calculator, .locked, .upi:
            return .other(close: "toolbar:close")
        case .noteEdit:
            return .other(close: "noteedit:close")
        case .pay:
            return .other(close: "pay:close")
        case .trade:
            return .other(close: "trade:close")
        case .pot:
            return .other(close: "pot:close")
        case .market:
            return .other(close: "toolbar:close")
        case .bar:
            return .other(close: "bar:close|toolbar:close")
        case .translate:
            guard let tp = translatePanel else { return .other(close: "translate:close") }
            if tp.picking == .to { return .translatePick }
            return .translate(ready: !tp.written.isEmpty, target: tp.to)
        case .shorten:
            return .other(close: "shorten:close")
        }
    }

    /// Types what the tour needs typed, a letter at a time, the way the
    /// website's keyboard does: the search query, or Sofía's reply.
    private func tourAutotype(_ state: TourCoach.State) {
        guard !tourTyping else { return }
        if case .search(let tab, let view, let query) = state.panel, let sv = search,
           tab == TourCoach.searchTab(step: state.step),
           let q = TourCoach.searchQuery(step: state.step) {
            if case .loading = view { return }
            // Once per step on this tab: the step's own query, replacing
            // whatever an earlier chat left in the box.
            let key = "\(state.step):search:\(ObjectIdentifier(sv).hashValue):\(tab)"
            guard tourTyped != key else { return }
            tourTyped = key
            guard query != q else { return }
            if !query.isEmpty { sv.startOver() }
            typeForTour(q, append: { [weak sv] in sv?.queryEditor.append($0) })
            return
        }
        if let text = TourCoach.autotype(state) {
            let key = "\(state.step):field:\(ObjectIdentifier(hud ?? content).hashValue)"
            guard tourTyped != key else { return }
            tourTyped = key
            if let box = translatePanel?.editor, surface == .translate {
                typeForTour(text, append: { [weak box] in box?.append($0) })
                return
            }
            typeForTour(text, append: { [weak self] in self?.hostInsert($0) }) { [weak self] in
                self?.updateCandidates()
                self?.notifyHUD()
            }
        }
    }

    private func typeForTour(_ text: String, append: @escaping (String) -> Void,
                             done: (() -> Void)? = nil) {
        tourTyping = true
        let letters = text.map(String.init)
        for (i, letter) in letters.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 + Double(i) * 0.045) { [weak self] in
                guard let self else { return }
                append(letter)
                if i == letters.count - 1 {
                    self.tourTyping = false
                    done?()
                    self.applyTourHint()
                }
            }
        }
    }

    /// Where a coach target is, in `content`'s coordinates. "a|b" tries each;
    /// a trailing "*" takes the topmost visible match.
    private func coachRect(_ target: String) -> CGRect? {
        for id in target.split(separator: "|").map(String.init) {
            if let v = findCoachView(id), let r = visibleRect(of: v) { return r }
        }
        return nil
    }

    private func findCoachView(_ id: String) -> UIView? {
        let prefix: String? = id.hasSuffix("*") ? String(id.dropLast()) : nil
        var best: (view: UIView, y: CGFloat)?
        func visit(_ v: UIView) -> Bool {
            if v.isHidden || v.alpha < 0.02 { return false }
            if let ident = v.accessibilityIdentifier {
                if let prefix {
                    if ident.hasPrefix(prefix), let r = visibleRect(of: v), r.height > 8,
                       best == nil || r.minY < best!.y {
                        best = (v, r.minY)
                    }
                } else if ident == id, visibleRect(of: v) != nil {
                    best = (v, 0)
                    return true
                }
            }
            for sub in v.subviews where visit(sub) { return true }
            return false
        }
        _ = visit(content)
        return best?.view
    }

    /// The part of a view that can actually be seen: clipped by every
    /// scrolling or clipping ancestor, nil when nothing is left.
    private func visibleRect(of v: UIView) -> CGRect? {
        var rect = v.convert(v.bounds, to: content)
        var node = v.superview
        while let n = node, n !== content {
            if n.isHidden || n.alpha < 0.02 { return nil }
            if n.clipsToBounds || n is UIScrollView {
                rect = rect.intersection(n.convert(n.bounds, to: content))
            }
            node = n.superview
        }
        guard node === content else { return nil }
        rect = rect.intersection(content.bounds)
        return rect.isNull || rect.width < 4 || rect.height < 4 ? nil : rect
    }

    private func showTourCoach(rect: CGRect, label: String) {
        let ring = tourRing ?? {
            let r = CAShapeLayer()
            r.fillColor = nil
            r.strokeColor = Glass.accentPrimary.cgColor
            r.lineWidth = 2.5
            if !Glass.reduceMotion {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1
                pulse.toValue = 0.3
                pulse.duration = 0.75
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                r.add(pulse, forKey: "pulse")
            }
            r.zPosition = 50
            content.layer.addSublayer(r)
            tourRing = r
            return r
        }()
        ring.frame = content.bounds
        // Along the top strip a ring outside the target is cut off by the
        // sheet's edge, so it hugs the target's own outline there.
        let onStrip = rect.minY < 6
        let inset: CGFloat = onStrip ? 1.25 : -3
        let radius: CGFloat = onStrip ? min(rect.height / 2, 12) - 1.25
                                      : min(Glass.radiusKey + 3, rect.height / 2 + 3)
        ring.path = UIBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset),
                                 cornerRadius: radius).cgPath

        let tag = tourLabel ?? {
            let l = TourLabelView()
            l.layer.zPosition = 51
            content.addSubview(l)
            tourLabel = l
            return l
        }()
        if tag.superview !== content { content.addSubview(tag) }
        content.bringSubviewToFront(tag)
        tag.text = label
        let size = tag.sizeThatFits(.zero)
        let gap: CGFloat = 5
        // Above the target when there is room (keys, cards), below it along
        // the strip, like the website's pill.
        let above = rect.minY - size.height - gap >= 0 && rect.minY > Glass.toolbarHeight - 4
        let x = min(max(6, rect.midX - size.width / 2), content.bounds.width - size.width - 6)
        let y = above ? rect.minY - size.height - gap : rect.maxY + gap
        tag.pointsUp = !above
        tag.arrowX = rect.midX - x
        tag.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func clearTourCoach() {
        tourRing?.removeFromSuperlayer()
        tourRing = nil
        tourLabel?.removeFromSuperview()
        tourLabel = nil
    }

    /// `knownBefore` is the text before the cursor when the caller already
    /// knows it. Reading it from the proxy is a round trip to the HOST app —
    /// the most expensive thing a keyboard does per key — so a caller that
    /// just inserted something passes what the field now holds instead of
    /// asking across the process a second time.
    private func syncAutoShift(knownBefore: String? = nil) {
        // Respect the FIELD's capitalization type like the system keyboard:
        // .none fields (usernames, searches) never auto-shift.
        let wants: Bool
        switch textDocumentProxy.autocapitalizationType ?? .sentences {
        case .none: wants = false
        case .allCharacters: wants = true
        case .words:
            let before = knownBefore ?? beforeContext
            wants = before?.isEmpty != false || before?.hasSuffix(" ") == true
        default:
            wants = WordTracker.wantsCapital(
                beforeContext: knownBefore ?? beforeContext)
        }
        keyboardView.syncAutoShift(wantsCapital: wants)
    }

    /// What this field allows (FORMAT.md "When Glyf autocorrects"): nothing
    /// in secure, email, URL, username, code and number fields; no
    /// autocorrect where the field or the user turned it off; no learning in
    /// fields that hold names or when learning is paused.
    private var typingPolicy: TypingEngine.Policy {
        let proxy = textDocumentProxy
        if isSecureField { return [] }
        switch proxy.keyboardType ?? .default {
        case .URL, .emailAddress, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad, .namePhonePad:
            return []
        default: break
        }
        let quiet: [UITextContentType] = [.URL, .emailAddress, .username, .password, .newPassword, .oneTimeCode,
                                          .creditCardNumber, .telephoneNumber]
        // The type kept for this field: iOS can answer nil on a later read.
        let contentType = fieldContentType
        if let type = contentType, quiet.contains(type) { return [] }
        let s = SettingsStore.current
        var policy: TypingEngine.Policy = .all
        if !s.autocorrect || proxy.autocorrectionType == .no || proxy.keyboardType == .twitter
            || proxy.keyboardType == .webSearch {
            policy.remove(.autocorrect)
        }
        // A field that turns autocorrect off (search bars) teaches nothing:
        // "teh" typed twice into Safari's search bar was never fixed in
        // Messages again (RESEARCH-IMPROVEMENTS-APP 12).
        if proxy.autocorrectionType == .no || proxy.keyboardType == .webSearch {
            policy.remove(.learning)
        }
        if let type = contentType, [.name, .givenName, .familyName, .nickname].contains(type) {
            policy.remove(.autocorrect)
        }
        if s.vocabLearning == false { policy.remove(.learning) }
        return policy
    }

    /// Where autocorrect is off but learning is on (the "Autocorrect"
    /// setting off, X's composer), only words autocorrect would have left
    /// alone are learned. A name field learns what it's given.
    private var learnsOnlyWordsItWouldKeep: Bool {
        !SettingsStore.current.autocorrect || textDocumentProxy.keyboardType == .twitter
    }

    /// The person's own names are words to the engine, whatever the
    /// dictionary makes of them (2026-10-07 probe: "hi arpit" offered
    /// armpit): each word of a saved name is kept, once per spelling. The
    /// vault's details that are names too (first and last name, company,
    /// city, state) are never autocorrected (2026-11-04).
    private var seededNames: Set<String> = []
    /// The text before the caret at the last strip update (PhraseMemory).
    private var phraseSeen = ""
    private func seedOwnNames() {
        guard let engine = typing else { return }
        let fields = VaultStore.shared.load().fields
        func words(_ values: [String]) -> Set<String> {
            Set(values.flatMap { $0.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "-" }).map(String.init) }
                .filter { $0.count >= 2 })
        }
        let names = words(fields.filter { $0.kind == "name" }.map(\.value))
        let details = words(["givenName", "familyName", "company", "city", "state"]
            .flatMap { Smart.detailsFor(kind: $0, fields: fields).map(\.value) })
        engine.setOwnNames(names.union(details).sorted())
        guard names != seededNames else { return }
        for name in names.subtracting(seededNames) { engine.keep(name) }
        seededNames = names
        TypingStore.shared.scheduleSave()
    }

    /// The website's smart strip: a sum you just typed, or the saved detail
    /// the sentence is asking for, offered as one chip above the keys.
    private func updateSmartChip() -> Bool {
        guard surface == .none, !isSecureField else {
            toolbar.showSmart(nil)
            return false
        }
        // Smart answers, prices, pastes and AI suggestions are Plus (Arpit,
        // 2026-12-13); free keeps the chips of its own tools: sums (the
        // Calculator) and vault details. The app's tour still shows them all,
        // since that is what it teaches.
        let freeStrip = !Entitlements.allows("stripChips") && tourStep == nil
        let before = beforeContext ?? ""
        // The chip that was up: typed past it? (docs/STRIP-POLICY.md)
        if let doc = documentID { stripPolicy.enter(field: doc.uuidString) }
        switch stripPolicy.observe(before: before, now: Date().timeIntervalSince1970) {
        case .nothing, .ignored: break
        case .pasteIgnored:
            // A copy shows once: typed past, it is done.
            ClipContext.markDone()
            cachedPaste = nil
            lastClipProbe = 0
        }
        // A mail that just landed at the temp address comes first: its code
        // is what the field is waiting for.
        if !freeStrip, let mail = mailChip {
            if Date().timeIntervalSince(mail.at) < 300, tourStep == nil {
                cancelSuggestion()
                if present(mail.chip) { return true }
            } else {
                mailChip = nil
            }
        }
        let tail = String(before.suffix(120))
        notePhrases(before)
        // Something just copied rides in the strip as one chip, never as a
        // second row: history's copy when we already have it, otherwise the
        // offer itself (tapping reads, which is the moment iOS asks).
        // History only knows a copy once it has been read; a newer one shows
        // as an offer instead of the older text.
        var paste = pasteOffer(tailEmpty: tail.isEmpty)
        // A digit pad can only take digits: a copied link is no offer there.
        if keyboardView.context.isPad, let p = paste,
           !p.allSatisfy({ $0.isNumber || "+-() .".contains($0) }) {
            paste = nil
        }
        let rates = RatesStore.shared.snapshot()
        let ownWallet = SettingsStore.current.walletAddress
        // Where the phone last was, for sunrise and sunset (the app shares it).
        if let lat = SettingsStore.current.lastLat, let lon = SettingsStore.current.lastLon { Smart.lastLocation = (lat, lon) }
        let vault = VaultStore.shared.load()
        var chip = Smart.chip(for: tail, fields: vault.fields,
                              paste: paste, field: fieldHint(emptyField: before.isEmpty),
                              rates: rates, ownWallet: ownWallet,
                              indianGrouping: (SettingsStore.current.region ?? "IN") == "IN",
                              region: SettingsStore.current.region ?? Locale.current.region?.identifier,
                              linkContext: String(before.suffix(2048)))
        // "glyf" just typed: offer to share Glyf's link (Arpit, 2026-12-13),
        // on every plan, unless the app's switch is off.
        if chip == nil, paste == nil, ShareGlyf.offer(before: before) {
            chip = .action(label: "Share Glyf", query: "", intent: "shareglyf")
        }
        // A long link just typed or pasted: its tinyurl.com one (Plus;
        // Arpit, 2026-12-14). A link with trackers is offered their removal
        // first, by Smart.
        if chip == nil, hasFullAccess, Entitlements.allows(LinkShortener.toolID),
           let found = LinkShortener.linkToShorten(before: before) {
            chip = .action(label: LinkShortener.title, query: found.link, intent: "shorten")
        }
        if freeStrip {
            // A cashtag's price and its CoinGecko chart are free (Arpit,
            // 2026-12-15, for the CoinGecko track's judges); the rest of the
            // money chips stay Plus.
            let ticker = Entitlements.allows("cashtags") && tail.contains("$") ? Smart.cashtag(in: tail) : nil
            if let c = chip, !Self.isShareChip(c),
               !Entitlements.freeChipKinds.contains(Self.chipKind(c).components(separatedBy: ":")[0]),
               !(ticker != nil && Self.chipKind(c) == "money") {
                chip = nil
            }
            if chip == nil, hasFullAccess, let ticker {
                RatesStore.shared.ensureToken(ticker) { [weak self] in self?.updateCandidates() }
                RatesStore.shared.ensureFiat { [weak self] in self?.updateCandidates() }
            }
            cancelSuggestion()
            return present(chip)
        }
        // Without the wallet on, nothing to send or buy; a price keeps its
        // token so Chart still opens CoinGecko's card (Buy and Sell there ask
        // for the wallet).
        if !GlyfToolbar.walletOn {
            switch chip {
            // A copied address still pastes; it just isn't paid.
            case .pay(_, _, _, let copied?)?, .buy(_, _, _, let copied?)?: chip = .paste(text: copied)
            case .pay?, .buy?, .trade?: chip = nil
            // The pot and pay links are the wallet's too; a bill split is still sums.
            case .action(_, _, let intent)? where intent.hasPrefix("near:"): chip = nil
            case .convert(var c)? where c.request != nil: c.request = nil; chip = .convert(c)
            default: break
            }
        }
        // A copied UPI ID or UPI QR link pays like a copied wallet address
        // (Arpit, 2026-12-13: "copying qr or upi id shud also show pay
        // strip"); a copied QR picture offers to read it. India, Plus.
        if let c = upiChip(current: chip, paste: paste, tailEmpty: tail.isEmpty) { chip = c }
        // The person's own shorthand of the same name wins over ";date".
        if case .convert(let c)? = chip, Smart.builtInShortcuts.contains(c.source),
           Shorthand.expansion(for: c.source, in: vault) != nil {
            chip = nil
        }
        // An email field with nothing in it and no email saved: a temp
        // address in one tap.
        if before.isEmpty, (textDocumentProxy.documentContextAfterInput ?? "").isEmpty,
           hasFullAccess, fieldHint(emptyField: true).kind == "email", chip == nil {
            chip = .tempAddress(live: TempMailWatcher.shared.address)
        }
        // Your emails, with a temp address beside them, wherever one is asked
        // for (Arpit, 2026-10-01: "i should also see a temp mail option").
        if hasFullAccess, let c = chip { chip = Self.withTempMail(c) }
        // An address on screen or copied: a wallet (Send) or a token (Buy)?
        // Only a lookup can tell; the strip is arranged again when it lands.
        if chip == nil, hasFullAccess, GlyfToolbar.walletOn,
           let address = Smart.addressToCheck(in: tail, paste: paste, rates: rates, ownWallet: ownWallet) {
            RatesStore.shared.ensureAddress(address) { [weak self] in self?.updateCandidates() }
        }
        // An amount or a ticker with no rate yet: ask for one; the strip is
        // arranged again when it lands.
        // A character test first: neither pattern can match without one, and
        // this runs on text that is usually just words.
        if chip == nil, hasFullAccess, tail.contains(where: { $0 == "$" || $0.isNumber }) {
            if tail.contains("$"), let ticker = Smart.cashtag(in: tail) {
                RatesStore.shared.ensureToken(ticker) { [weak self] in self?.updateCandidates() }
                RatesStore.shared.ensureFiat { [weak self] in self?.updateCandidates() }
            } else if let coin = Smart.coinAmount(in: tail) {
                RatesStore.shared.ensureToken(coin.symbol) { [weak self] in self?.updateCandidates() }
            } else if tail.contains(where: \.isNumber), Smart.looksLikeMoney(tail) || Smart.currencyPair(in: tail) != nil {
                RatesStore.shared.ensureFiat { [weak self] in self?.updateCandidates() }
            }
        }
        // The weather where the phone is (Open-Meteo, keyless): "is it going
        // to rain", "weather tomorrow". Asked for when the question shows;
        // the strip is arranged again when it lands.
        if chip == nil, hasFullAccess, Smart.weatherAsk(in: tail) != nil,
           let lat = SettingsStore.current.lastLat, let lon = SettingsStore.current.lastLon {
            let region = (SettingsStore.current.region ?? Locale.current.region?.identifier ?? "").uppercased()
            let fahrenheit = ["US", "LR", "MM", "BS", "BZ", "KY", "PW"].contains(region)
            WeatherStore.shared.ensure(lat: lat, lon: lon, fahrenheit: fahrenheit) { [weak self] in self?.updateCandidates() }
            if let w = Smart.weather, w.fahrenheit == fahrenheit, let a = Smart.weatherAnswer(in: tail, snapshot: w) { chip = .convert(a) }
        }
        // A sentence the person keeps sending offers its next word in the
        // word slots (updateCandidates), not the rest of it as a chip (D108).
        // Talk of a call: a Google Meet link where it's wanted, the Meet key's
        // behaviour surfaced (research 2026-10-07), only with Meet connected.
        if chip == nil, hasFullAccess, GoogleAccess.hasMeet, Smart.asksToCall(tail) {
            chip = .action(label: "Add a Meet link", query: "", intent: "meet")
        }
        // The tour keeps the strip for the step it is coaching.
        if let step = tourStep {
            // A detail's first letters offer nothing mid-tour: the chats type
            // their own words.
            if case .details(_, _, let typed)? = chip, !typed.isEmpty { chip = nil }
            if let c = chip, !TourCoach.allowsChip(Self.chipKind(c), step: step, copied: tourCopied) { chip = nil }
            toolbar.showSmart(chip)
            return chip != nil
        }
        // Nothing local to say? Let the model look at the sentence and name
        // the thing Glyf could do with it (the website's coach).
        if chip == nil {
            // A question for a fact shows "AI answer" as it is typed (Arpit,
            // 2026-09-30: "we can detect questions too with what where like
            // words"), with no wait for the server's read.
            if hasFullAccess, SettingsStore.current.candidates, let q = Smart.question(in: tail) {
                cancelSuggestion()
                chip = .action(label: "AI answer", query: q, intent: "answer")
            // The answer is stored for the trimmed sentence: people end with a space.
            } else if let cached = suggestedChip,
               suggestedFor == tail.trimmingCharacters(in: .whitespacesAndNewlines) {
                // An email the server read the sentence asking for gets Temp too.
                chip = hasFullAccess ? Self.withTempMail(cached) : cached
            } else {
                askForSuggestion(tail)
            }
        } else {
            cancelSuggestion()
        }
        return present(chip)
    }

    // MARK: Strip policy (docs/STRIP-POLICY.md)

    /// Shows the chip if the policy lets it come now; otherwise the word
    /// slots keep the strip (and a pause brings the chip back for another look).
    private func present(_ chip: Smart.Chip?) -> Bool {
        guard let chip else {
            toolbar.showSmart(nil)
            return false
        }
        let kind = Self.policyKind(chip)
        let id = Self.policyID(chip)
        let now = Date().timeIntervalSince1970
        guard StripPolicy.allowed(kind, in: policyField),
              stripPolicy.allows(kind, id: id, now: now) else {
            // A longer trade typed on past a shorter one ("buy $20 of eth"
            // → "… every day for a week") is the same intent growing, not
            // a no: look again once the quiet is over, without a keystroke.
            if case .trade = chip, stripPolicy.quietUntil > now {
                recheckChip(after: stripPolicy.quietUntil - now + 0.05)
            }
            toolbar.showSmart(nil)
            return false
        }
        let before = beforeContext
        let word = WordTracker.currentWord(beforeContext: before)
        let policy = typingPolicy
        let midWord = !word.isEmpty && (word.first?.isLetter ?? false)
            && SettingsStore.current.candidates && policy.contains(.suggestions)
            && !WordTracker.insideLinkOrAddress(beforeContext: before)
        let typing = StripPolicy.Typing(
            sinceEdit: CACurrentMediaTime() - lastEditAt,
            midWord: midWord,
            undoOnOffer: word.isEmpty && undoableCorrection(before: before) != nil,
            fixPending: { [weak self] in
                self?.suggestions(for: word, before: before, policy: policy)?.autocorrect != nil
            })
        switch stripPolicy.timing(kind, id: id, typing: typing) {
        case .now:
            toolbar.showSmart(chip)
            stripPolicy.shown(kind, id: id, before: before ?? "", now: now)
            return true
        case .wait(let seconds):
            toolbar.showSmart(nil)
            recheckChip(after: seconds)
            return false
        case .words:
            toolbar.showSmart(nil)
            return false
        }
    }

    private func recheckChip(after seconds: TimeInterval) {
        chipRecheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.chipRecheck = nil
            self?.updateCandidates()
        }
        chipRecheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.02, execute: work)
    }

    /// A chip tapped: wanted.
    private func noteChipUsed(_ chip: Smart.Chip) {
        stripPolicy.used()
    }

    /// Passwords get nothing; codes, cards and digit pads only what they
    /// are for (a saved detail, a copy, a mail's code).
    private var policyField: StripPolicy.Field {
        if isSecureField { return .secret }
        if let type = fieldContentType {
            if [.password, .newPassword].contains(type) { return .secret }
            if [.oneTimeCode, .creditCardNumber].contains(type) { return .code }
        }
        if keyboardView.context.isPad { return .code }
        switch textDocumentProxy.keyboardType {
        case .numberPad?, .decimalPad?, .phonePad?, .asciiCapableNumberPad?: return .code
        default: return .normal
        }
    }

    static func policyKind(_ chip: Smart.Chip) -> StripPolicy.Kind {
        if chip.copiedText != nil { return .paste }
        switch chip {
        case .calc, .money, .convert: return .answer
        case .vault, .details, .tempAddress: return .fill
        case .paste: return .paste
        case .pay, .buy, .trade: return .pay
        case .action(_, _, let intent):
            return intent == "meet" ? .plan : intent.hasPrefix("upi") ? .pay : .ai
        case .event, .booking: return .plan
        case .tempMail: return .mail
        }
    }

    /// The same chip for the same text: its kind and what it offers (an AI
    /// chip also by what it would ask).
    static func policyID(_ chip: Smart.Chip) -> String {
        if case .action(let label, let query, let intent) = chip {
            return "ai|\(intent)|\(label)|\(query)"
        }
        return "\(chipKind(chip))|\(chip.value)"
    }

    /// An email chip gets a Temp mail part: your email and Temp, or two of
    /// yours and Temp.
    private static func withTempMail(_ chip: Smart.Chip) -> Smart.Chip {
        switch chip {
        case .vault(let f) where f.kind == "email":
            return .details(fields: [f], temp: true)
        case .details(let fields, false, "") where fields.first?.kind == "email":
            return .details(fields: Array(fields.prefix(2)), temp: true)
        default:
            return chip
        }
    }

    private static func chipKind(_ chip: Smart.Chip) -> String {
        switch chip {
        case .calc: return "calc"
        case .money: return "money"
        case .vault(let f): return "vault:\(f.kind)"
        case .details(let fields, _, _): return "vault:\(fields.first?.kind ?? "")"
        case .convert: return "convert"
        case .paste: return "paste"
        case .pay: return "pay"
        case .buy: return "buy"
        case .trade(let t): return "trade|\(t.title)"
        case .action: return "action"
        case .event: return "event"
        case .booking: return "booking"
        case .tempMail: return "tempmail"
        case .tempAddress: return "tempaddress"
        }
    }

    /// What the focused field is asking for. iOS tells a keyboard extension
    /// nothing about labels, so this reads the signals it does give: the
    /// keyboard type, and for names the pairing of word-capitalisation with a
    /// Next key. (Android reads the real hint — see Autofill.kt.)
    private func fieldHint(emptyField: Bool) -> Smart.FieldHint {
        guard !isSecureField else { return .none }
        let proxy = textDocumentProxy
        var kind: String?
        // What the field says it holds, when the app or the website declares
        // it (autocomplete="email", "postal-code", "given-name"): iOS shares
        // that much with a keyboard, never a field's label or placeholder
        // (measured 2026-10-02 on iOS 26.5; Arpit: "if field says email, we
        // can suggest"). Phone fields never come: iOS shows its own pad there.
        switch fieldContentType {
        case .emailAddress?, .username?: kind = "email"
        case .telephoneNumber?: kind = "phone"
        // A card box offers the saved card (shown as its last four).
        case .creditCardNumber?: kind = "card"
        case .fullStreetAddress?, .streetAddressLine1?: kind = "address"
        case .postalCode?: kind = "postcode"
        // City and state come out of the saved address (research 2026-10-07:
        // forms ask for them one box at a time).
        case .addressCity?: kind = "city"
        case .addressState?: kind = "state"
        case .addressCityAndState?: kind = "cityState"
        case .name?, .nickname?: kind = "name"
        case .givenName?: kind = "givenName"
        case .familyName?: kind = "familyName"
        // A search box (Safari's address bar) is asking what to look for,
        // not for your link, whatever it declares.
        case .URL?: kind = proxy.keyboardType == .webSearch ? nil : "link"
        case .organizationName?: kind = "company"
        default: break
        }
        if kind == nil {
            switch proxy.keyboardType {
            case .emailAddress: kind = "email"
            case .phonePad, .namePhonePad: kind = "phone"
            // A web address field may want your site; a search box (Safari's
            // address bar) is asking what to look for, not for your link.
            case .URL: kind = "link"
            default: break
            }
        }
        if kind == nil, proxy.autocapitalizationType == .words,
           proxy.returnKeyType == .next {
            kind = "name"
        }
        return Smart.FieldHint(kind: kind, empty: emptyField)
    }

    /// The field's declared content type, kept for the field: iOS can say it
    /// once and nil on a later read of the same field.
    private var contentTypeSeen: (doc: UUID, type: UITextContentType)?
    private var fieldContentType: UITextContentType? {
        let proxy = textDocumentProxy
        guard let doc = documentID else { return proxy.textContentType ?? nil }
        if let type = proxy.textContentType ?? nil {
            contentTypeSeen = (doc, type)
            return type
        }
        if let seen = contentTypeSeen, seen.doc == doc { return seen.type }
        return nil
    }

    /// The field's document, or nil between fields. Swift reads the proxy's
    /// documentIdentifier as a UUID that is always there, and the nil iOS
    /// hands back while moving between web form fields crashed the keyboard
    /// (2026-10-02), so it is asked for without bridging.
    private var documentID: UUID? {
        let proxy = textDocumentProxy as AnyObject
        let getter = NSSelectorFromString("documentIdentifier")
        guard proxy.responds(to: getter),
              let id = proxy.perform(getter)?.takeUnretainedValue() as? NSUUID else { return nil }
        return id as UUID
    }

    /// Debounced, cancellable, and never for a half-typed word: a pause of
    /// 700ms on a real sentence is the only thing that asks. It never spends
    /// a run: suggestions have their own allowance on the server.
    private func askForSuggestion(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only once the person agreed to it ("What Glyf sends" in the app).
        // Never a password, a code or a card number, whether the field says
        // so or the text looks like one.
        let secretTypes: [UITextContentType] = [.password, .newPassword, .oneTimeCode, .creditCardNumber]
        guard hasFullAccess, !isSecureField, surface == .none,
              !(fieldContentType.map { secretTypes.contains($0) } ?? false),
              SecretScanner.scan(trimmed) == .clean,
              SettingsStore.current.candidates, SettingsStore.current.aiSuggest == true,
              trimmed.count >= 12, trimmed.split(separator: " ").count >= 3,
              trimmed != suggestedFor,
              glyfWrote.isEmpty || !trimmed.hasSuffix(glyfWrote)
        else { return }
        cancelSuggestion()
        let fields = VaultStore.shared.load().fields
        let kinds = SettingsStore.current.aiUsesVault == false ? [] : Array(Set(fields.map(\.kind))).sorted()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.suggestTask = BackendClient.shared.suggestAction(text: trimmed, kinds: kinds, onAction: {
                [weak self] action in
                // The model named one of Glyf's tools: its chip opens that
                // tool with the values filled in (AIAction).
                guard let self, self.surface == .none, let chip = action.chip,
                      GlyfToolbar.walletOn || !action.tool.hasPrefix("near."),
                      String((self.beforeContext ?? "").suffix(120))
                        .trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
                self.suggestedFor = trimmed
                self.suggestedChip = chip
                self.updateCandidates()
            }) {
                [weak self] intent, label, query in
                guard let self, self.surface == .none else { return }
                let before = self.beforeContext ?? ""
                // The sentence moved on while we were asking: drop it.
                guard String(before.suffix(120))
                    .trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
                if intent == "detail" {
                    // The model named the kind; the value is this phone's own.
                    guard let field = fields.first(where: { $0.kind == label }) else { return }
                    self.suggestedFor = trimmed
                    self.suggestedChip = .vault(field: field)
                } else {
                    self.suggestedFor = trimmed
                    self.suggestedChip = .action(label: label, query: query, intent: intent)
                }
                self.updateCandidates()
            }
        }
        suggestWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    private func cancelSuggestion() {
        suggestWork?.cancel()
        suggestWork = nil
        suggestTask?.cancel()
        suggestTask = nil
    }

    private func updateCandidates() {
        // A scheduled pass is now redundant, whoever asked for this one.
        candidatesWork?.cancel()
        candidatesWork = nil
        let tC = Perf.mark()
        defer {
            Perf.say("candidates=\(Perf.ms(tC))ms chip=\(self.tChip)ms engine=\(self.tEngine)ms strip=\(self.tStrip)ms")
            Perf.reportHostReads() // end of the cycle: the whole keystroke's crossings
        }
        defer { applyTourHint() }         // the strip changed under the ring
        let tCh = Perf.mark()
        let chipOwns = updateSmartChip()
        tChip = Perf.ms(tCh)
        if chipOwns { return }            // one chip owns the strip
        let policy = typingPolicy
        guard SettingsStore.current.candidates, policy.contains(.suggestions), surface == .none else {
            toolbar.showSuggestions([])
            return
        }
        let before = beforeContext
        let word = WordTracker.currentWord(beforeContext: before)
        if word.isEmpty {
            if let corr = undoableCorrection(before: before) {
                // Apple's way: what was typed, in quotes, in the first slot; a
                // tap puts it back and teaches the engine. The next words
                // keep the other two slots once the space is in.
                var items: [GlyfToolbar.Suggestion] = [.init(text: corr.original, kind: .undo)]
                if let engine = typing, corr.tail == " ",
                   let previous = WordTracker.previousWord(beforeContext: before) {
                    items += engine.predictions(
                        previous: previous, beforePrevious: WordTracker.wordBeforePrevious(beforeContext: before),
                        policy: policy).prefix(2).map { GlyfToolbar.Suggestion(text: $0, kind: .word) }
                }
                toolbar.showSuggestions(items)
            } else if let engine = typing, before?.hasSuffix(" ") == true,
                      let previous = WordTracker.previousWord(beforeContext: before) {
                var words = engine.predictions(
                    previous: previous, beforePrevious: WordTracker.wordBeforePrevious(beforeContext: before),
                    policy: policy)
                // A sentence the person keeps sending offers its next word
                // first: a word at a time, never the rest as a phrase (D108).
                if policy.contains(.learning), let next = PhraseMemoryStore.shared.memory.nextWord(
                    after: String((before ?? "").suffix(120)), today: TypingText.day()) {
                    words = [next] + words.filter { $0.lowercased() != next.lowercased() }
                }
                var items = words.map { GlyfToolbar.Suggestion(text: $0, kind: .word) }
                // The word just finished brings its emoji to the last slot.
                if let e = EmojiWords.emoji(for: previous) { items = Array(items.prefix(2)) + [.init(text: e, kind: .emoji)] }
                toolbar.showSuggestions(items)
            } else {
                toolbar.showSuggestions([])
            }
            return
        }
        lastCorrection = nil
        // Inside a link, an email or a handle the letters are no word: "com"
        // of alex@example.com offered come, company (2026-10-14).
        if WordTracker.insideLinkOrAddress(beforeContext: before) {
            toolbar.showSuggestions([])
            return
        }
        let tE = Perf.mark()
        let sMaybe = suggestions(for: word, before: before, policy: policy)
        tEngine = Perf.ms(tE)
        guard let s = sMaybe else {
            toolbar.showSuggestions([])
            return
        }
        let tSt = Perf.mark()
        defer { tStrip = Perf.ms(tSt) }
        // The word being typed is never one of the three (Arpit, 2026-10-07:
        // "i dont like the typed word as first suggestion in quotes, feels
        // like we are wasting a suggestion"): the fix in bold, then other
        // words, all of them somewhere to go. Keeping a word the space bar
        // would fix is a backspace right after it (the undo chip), which
        // also teaches it.
        let others = s.alternatives.map { GlyfToolbar.Suggestion(text: $0, kind: .word) }
        var items: [GlyfToolbar.Suggestion]
        if let fix = s.autocorrect {
            // With "Correct automatically" off the space keeps the word, so
            // the fix is offered as a plain word rather than promised in bold.
            let fixKind: GlyfToolbar.Suggestion.Kind =
                SettingsStore.current.autocorrectApply == false ? .word : .correction
            items = [.init(text: fix, kind: fixKind)] + others.prefix(2)
        } else {
            items = Array(others.prefix(3))
            // A word typed in full brings its emoji ("pizza" → 🍕) to the
            // last slot, the way Gboard's and Apple's bars do.
            if let e = EmojiWords.emoji(for: word) { items = Array(items.prefix(2)) + [.init(text: e, kind: .emoji)] }
        }
        toolbar.showSuggestions(items)
    }

    private func suggestions(for word: String, before: String?, policy: TypingEngine.Policy) -> TypingEngine.Suggestions? {
        guard let engine = typing else { return nil }
        // A number is not a misspelt word, and a ;trigger is on its way to
        // becoming shorthand: neither wants the dictionary's guesses.
        guard let first = word.first, !first.isNumber, first != ";" else { return nil }
        let head = String((before ?? "").dropLast(word.count))
        // ";" splits words, so a trigger reaches here as "otw" with the
        // semicolon just before it.
        if head.last == ";" { return nil }
        return engine.suggestions(
            typed: word,
            touches: wordTouchesFor == word ? wordTouches : nil,
            previous: WordTracker.previousWord(beforeContext: before),
            beforePrevious: WordTracker.wordBeforePrevious(beforeContext: before),
            sentenceStart: WordTracker.wantsCapital(beforeContext: head),
            policy: policy)
    }

    /// A word just ended (space, punctuation, return): expand a text
    /// replacement, or autocorrect it when the engine is sure, then learn
    /// what was actually kept.
    private func commitCurrentWord() {
        let before = beforeContext
        let word = WordTracker.currentWord(beforeContext: before)
        defer {
            wordTouches = []
            wordTouchesFor = ""
        }
        guard !word.isEmpty else { return }
        // A link, an email or a handle: its parts are not words to fix or learn.
        if WordTracker.insideLinkOrAddress(beforeContext: before) { return }
        let policy = typingPolicy
        let previous = WordTracker.previousWord(beforeContext: before)
        let head = String((before ?? "").dropLast(word.count))
        let sentenceStart = WordTracker.wantsCapital(beforeContext: head)

        if !policy.isEmpty, let phrase = TypingStore.shared.replacements[word.lowercased()] {
            replaceCurrentWord(with: phrase)
            lastCorrection = Correction(original: word, replacement: phrase, fromEngine: false)
            return
        }
        guard let engine = typing else { return }
        var kept = word
        // What this word may teach: a typo left standing teaches nothing.
        var learn = policy
        recentFixes.removeAll { Date().timeIntervalSince($0.at) > 300 }
        if let i = recentFixes.firstIndex(where: { $0.touched && $0.original.lowercased() == word.lowercased() }) {
            // Corrected, gone back into, and typed the same again: keep it.
            let refused = recentFixes.remove(at: i)
            if policy.contains(.learning) { engine.revert(typed: word, correction: refused.replacement) }
        } else if policy.contains(.autocorrect),
           let fix = suggestions(for: word, before: before, policy: policy)?.autocorrect, fix != word {
            // "Correct automatically" off: the word stands exactly as typed.
            // The strip is already offering the fix, so a tap still takes it
            // — nothing is changed behind the writer's back.
            if SettingsStore.current.autocorrectApply != false {
                replaceCurrentWord(with: fix)
                lastCorrection = Correction(original: word, replacement: fix, fromEngine: true)
                recentFixes.append(RecentFix(original: word, replacement: fix, at: Date()))
                if recentFixes.count > 8 { recentFixes.removeFirst(recentFixes.count - 8) }
                kept = fix
                // A capital typed mid-sentence was meant: twice, and it's a name.
                engine.noteCorrected(typed: word, fix: fix, sentenceStart: sentenceStart, policy: policy)
            } else {
                // Left standing but not chosen: typed twice it would become a
                // word and never be fixed again (RESEARCH-IMPROVEMENTS-APP 12).
                learn.remove(.learning)
            }
        } else if !policy.contains(.autocorrect), policy.contains(.learning), learnsOnlyWordsItWouldKeep,
                  engine.wouldFix(word, previous: previous,
                                  beforePrevious: WordTracker.wordBeforePrevious(beforeContext: before),
                                  sentenceStart: sentenceStart) {
            // Autocorrect switched off: what it would have fixed is a typo,
            // not a word to learn.
            learn.remove(.learning)
        }
        let autoCapitalized = sentenceStart && SettingsStore.current.autocapitalize
            && textDocumentProxy.autocapitalizationType != UITextAutocapitalizationType.none
        engine.commit(word: kept, previous: previous, autoCapitalized: autoCapitalized, policy: learn)
        TypingStore.shared.scheduleSave()
    }

    /// Replace the word being typed (suggestions, autocorrect, replacements).
    private func replaceCurrentWord(with replacement: String) {
        let word = WordTracker.currentWord(
            beforeContext: beforeContext)
        for _ in 0..<word.count { hostDelete() }
        hostInsert(replacement)
    }

    // MARK: Why there is no underline under a flagged word
    //
    // `UITextDocumentProxy` does carry `setMarkedText` — the provisional run
    // an IME composes in — and it works: marking a word and reading back
    // `documentContextBeforeInput` returns the text WITHOUT it, which is
    // exactly what a composing run should do.
    //
    // That is also why it cannot be used here. Everything this keyboard
    // knows about what you are writing comes from that context: the word
    // being typed, the previous word, whether a sentence is starting. Mark
    // the current word and the keyboard stops being able to see it.
    //
    // And it buys nothing: Messages draws no underline under marked text, so
    // the flag is invisible in the very place it was meant for. The honest
    // version of "don't change my words" is the one that ships — with
    // "Correct automatically" off the word stands exactly as typed and the
    // strip offers the fix for a tap.

    /// Put back what was typed before the last correction; an engine
    /// correction is never offered for that word again.
    @discardableResult
    private func undoLastCorrection() -> Bool {
        guard let corr = undoableCorrection(before: beforeContext), let before = beforeContext,
              let undo = WordTracker.undo(before: before, original: corr.original,
                                          replacement: corr.replacement, tail: corr.tail) else { return false }
        for _ in 0..<undo.delete { hostDelete() }
        hostInsert(undo.insert)
        lastCorrection = nil
        teachUndo(corr)
        return true
    }

    /// `ch` just went in after a word: a correction it made is undoable from
    /// here, and one it follows (`extending`, undoable just before it) moves
    /// its anchor here while what came after the fix is only marks and one
    /// space. Reads the host only when there is a correction to anchor.
    private func anchorCorrection(after ch: Character, extending: Correction?) {
        guard let corr = lastCorrection else { return }
        if corr.anchor == nil {
            lastCorrection?.anchor = beforeContext
            lastCorrection?.tail = String(ch)
        } else if let extending, let tail = WordTracker.undoTail(extending.tail, adding: ch) {
            lastCorrection?.anchor = beforeContext
            lastCorrection?.tail = tail
        }
    }

    /// An undone engine correction is never offered for that word again,
    /// and the word is kept (the "retype teaches" logic, PersonalLexicon.revert).
    private func teachUndo(_ corr: Correction) {
        guard corr.fromEngine, typingPolicy.contains(.learning) else { return }
        typing?.revert(typed: corr.original, correction: corr.replacement)
        TypingStore.shared.scheduleSave()
    }
}

// MARK: - KeyboardViewDelegate

extension GlyfKeyboardViewController: KeyboardViewDelegate {

    func kbInsert(_ text: String) {
        if let editor = inlineTarget {
            editor.append(text)
            return
        }
        // The host round trip below is the costliest part of a keystroke, so
        // it happens at most once: what the field will hold afterwards is
        // just what it held plus this character.
        let t0 = Perf.mark()
        var tHost: Double = 0
        var before: String?
        var readBefore = false
        /// A fix this punctuation makes, or one whose punctuation it follows
        /// ("teh!?"), stays undoable with the marks after it.
        var punctuation: Character?
        var extending: Correction?
        if text.count == 1, let ch = text.first {
            if WordTracker.correctionBoundaries.contains(ch) {
                punctuation = ch
                if lastCorrection?.anchor != nil { extending = undoableCorrection(before: beforeContext) }
                // Punctuation ends the word: correct it before the mark lands.
                commitCurrentWord()
            } else if !WordTracker.boundaries.contains(ch) || ch == "'" || ch == "’" {
                let th = Perf.mark()
                before = beforeContext
                tHost = Perf.ms(th)
                readBefore = true
                let current = WordTracker.currentWord(beforeContext: before)
                if current != wordTouchesFor {
                    wordTouches = Array(repeating: nil, count: current.unicodeScalars.count)
                }
                wordTouches.append(keyboardView.lastTapOffset)
                wordTouchesFor = current + text
            }
        }
        let tI = Perf.mark()
        hostInsert(text)
        let tInsert = Perf.ms(tI)
        if let ch = punctuation { anchorCorrection(after: ch, extending: extending) }
        let tS = Perf.mark()
        syncAutoShift(knownBefore: readBefore ? (before ?? "") + text : nil)
        let tShift = Perf.ms(tS)
        scheduleCandidates()
        Perf.say("key total=\(Perf.ms(t0))ms host=\(tHost)ms insert=\(tInsert)ms shift=\(tShift)ms")
    }

    func kbDeleteBackward() {
        // Backspace on an empty search box closes Search (Arpit, 16 Dec).
        if inlineTarget != nil, surface == .search, search?.queryIsEmpty == true {
            searchClosed()
            return
        }
        if let editor = inlineTarget {
            editor.deleteBackward()
            return
        }
        // Right after a glide, one backspace takes the whole word (iOS's way).
        if glideBackspace() { return }
        // Backspace right after a correction puts back what was typed (and
        // teaches the engine to leave that word alone).
        // After a fix made by punctuation ("the,") backspace deletes as usual.
        if let corr = undoableCorrection(before: beforeContext), corr.tail == " " {
            for _ in 0..<(corr.replacement.count + 1) { hostDelete() }
            hostInsert(corr.original)
            lastCorrection = nil
            teachUndo(corr)
        } else {
            lastCorrection = nil
            hostDelete()
        }
        // One read of the host's text, reused below: the delete has already
        // happened, so this IS what the field holds now.
        let before = beforeContext
        let current = WordTracker.currentWord(beforeContext: before)
        // Backing into a word the engine corrected ("cute" → "cut"): if the
        // original comes back, that correction was a mistake.
        if current.count >= 2 {
            let lower = current.lowercased()
            for i in recentFixes.indices where recentFixes[i].replacement.lowercased().hasPrefix(lower) {
                recentFixes[i].touched = true
            }
        }
        if wordTouches.count > current.unicodeScalars.count {
            wordTouches.removeLast(wordTouches.count - current.unicodeScalars.count)
        }
        wordTouchesFor = current
        syncAutoShift(knownBefore: before)
        scheduleCandidates()
    }

    func kbSpaceTapped() {
        if let editor = inlineTarget {
            editor.append(" ")
            return
        }
        let s = SettingsStore.current
        let now = Date()
        // Double-space → ". " (§6.1)
        if s.periodShortcut, now.timeIntervalSince(lastSpaceTap) < 0.45,
           WordTracker.canPeriodShortcut(beforeContext: beforeContext) {
            hostDelete()
            hostInsert(". ")
            lastSpaceTap = .distantPast
            syncAutoShift()
            scheduleCandidates()
            notifyHUD()
            return
        }
        lastSpaceTap = now

        // §6.7 shorthand: ;sig-style triggers expand on the space commit,
        // before autocorrect gets a look. Undo works like autocorrect undo.
        if !isSecureField,
           let token = Shorthand.pendingToken(
               beforeContext: beforeContext),
           let expansion = Shorthand.expansion(for: token, in: VaultStore.shared.load()) {
            let filled = fillShorthand(expansion)
            for _ in 0..<token.count { hostDelete() }
            hostInsert(filled.text)
            if filled.back > 0 {
                // {cursor}: typing goes on inside what was typed out.
                textDocumentProxy.adjustTextPosition(byCharacterOffset: -filled.back)
            } else {
                lastCorrection = Correction(original: token, replacement: filled.text, fromEngine: false)
                hostInsert(" ")
                lastCorrection?.anchor = beforeContext
                lastCorrection?.tail = " "
            }
            syncAutoShift()
            scheduleCandidates()
            notifyHUD()
            return
        }

        // Autocorrect + learning on commit (§6.1, Engine/Typing) — the
        // policy keeps secure fields untouched (§11.9).
        // "teh," then space: the fix stays undoable with its comma and space.
        let extending = lastCorrection?.anchor != nil ? undoableCorrection(before: beforeContext) : nil
        commitCurrentWord()
        hostInsert(" ")
        // A correction this space just made is undoable from here only.
        anchorCorrection(after: " ", extending: extending)
        syncAutoShift()
        scheduleCandidates()
        notifyHUD()
    }

    func kbReturnTapped() {
        if inlineTarget != nil, surface == .trade {
            // Return = done with the value (or the search); Swap stays a tap.
            trade?.endEditing()
            return
        }
        if inlineTarget != nil, surface == .pot {
            // Return = done typing the account, which is then checked.
            pot?.endEditing()
            return
        }
        if inlineTarget != nil, surface == .pay {
            // Return = done typing the amount; Send stays a deliberate tap.
            pay?.endAmount()
            return
        }
        if inlineTarget != nil, surface == .search {
            // Return runs a new query; on an empty box, or the query that
            // already ran, it closes Search (Arpit, 16 Dec).
            if search?.returnCloses == true { searchClosed() } else { search?.submit() }
            return
        }
        if inlineTarget != nil, surface == .emoji {
            // Return = done searching: emoji go back to the full grid, a
            // GIF or sticker query runs and its results become the board.
            emoji?.returnPressed()
            return
        }
        if inlineTarget != nil, case .connector = surface {
            connector?.exitSearch()
            calendarView?.returnPressed()
            return
        }
        if inlineTarget != nil, surface == .noteEdit {
            // A new line in a note, on from a shortcut, Save for a detail.
            noteEdit?.returnPressed()
            return
        }
        if inlineTarget != nil, surface == .translate {
            // Return = done: the translation stays in the message.
            translatePanel?.finish()
            return
        }
        if inlineTarget != nil, surface == .shorten {
            shortenPanel?.submit()
            return
        }
        if inlineTarget != nil, surface == .bar {
            // Return asks, like the send arrow.
            bar?.submit()
            return
        }
        if let editor = inlineTarget {
            editor.isActive = false
            inlineTarget = nil
            return
        }
        commitCurrentWord()
        // Return may send the message: what it said is the sentence to
        // remember, whatever the strip last saw (PhraseMemory).
        if let said = beforeContext, !said.isEmpty { phraseSeen = said }
        hostInsert("\n")
        syncAutoShift()
        updateCandidates()
    }

    func kbReturnHeld() {
        // In Glyf's own editors, a hold is a tap.
        guard inlineTarget == nil else { return kbReturnTapped() }
        commitCurrentWord()
        // A "send" field sends on any "\n" it's given; a line separator
        // still breaks the line and isn't caught as Return.
        hostInsert(textDocumentProxy.returnKeyType == .send ? "\u{2028}" : "\n")
        syncAutoShift()
        updateCandidates()
    }

    func kbGlobe(event: UIEvent?, key: KeyView, longPress: Bool) {
        if longPress, let event {
            handleInputModeList(from: key, with: event)
        } else {
            advanceToNextInputMode()
        }
    }

    func kbOpenEmoji() {
        setSurface(.emoji)
    }

    /// The mic beside space (where Apple puts dictation, on the iPhone Duo):
    /// Glyf's voice typing, behind the plan like the menu's Voice.
    func kbMic() {
        openTool("dictation")
    }

    // MARK: Cursor glide (space-bar trackpad)

    func kbCursorGlideBegan() {
        cursorMirror = currentCursorMirror()
    }

    func kbMoveCursor(graphemes: Int) {
        // The proxy's context lags a move by a frame or two, so it's only
        // re-read once the mirror has run out AND the host has had time.
        if cursorMirror?.isStale ?? true,
           CACurrentMediaTime() - lastCursorAdjust > 0.15 {
            cursorMirror = currentCursorMirror()
        }
        let offset = cursorMirror?.offset(forGraphemes: graphemes) ?? graphemes
        guard offset != 0 else { return }
        hostAdjust(byCharacterOffset: offset)
        lastCursorAdjust = CACurrentMediaTime()
    }

    func kbSpaceGestures() -> (glide: Bool, bar: Bool) {
        (glide: inlineTarget == nil, bar: inlineTarget == nil && !isSecureField)
    }

    func kbBindingsLive() -> Bool {
        // On free a held key still fires: runBinding opens a free tool or
        // shows what Plus has (2026-12-13).
        inlineTarget == nil && !isSecureField
    }

    func kbCursorGlideEnded() {
        cursorMirror = nil
        // Keyboard-driven moves don't come back as textDidChange, so caps
        // and candidates re-read the new position once the host settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.syncAutoShift()
            self?.updateCandidates()
        }
    }

    private func currentCursorMirror() -> CursorMirror {
        CursorMirror(before: beforeContext ?? "",
                     after: textDocumentProxy.documentContextAfterInput ?? "")
    }

    // MARK: Glide typing (Arpit, 2026-10-07: "implement glide typing, like
    // glide over keyboard to type; its guesses needs to be perfect too")

    /// The keys' invisible tap areas lean toward the letters the dictionary
    /// expects next (KeyTargets) — in the host's own text only: not in a
    /// password, not in Glyf's own fields, not inside a link or an address,
    /// and not where the field asks for no suggestions.
    func kbLetterOdds(pending: String) -> [UInt32: Float]? {
        guard inlineTarget == nil, !isSecureField, typingPolicy.contains(.suggestions),
              let typing else { return nil }
        let before = beforeContext
        guard !WordTracker.insideLinkOrAddress(beforeContext: before) else { return nil }
        let word = WordTracker.currentWord(beforeContext: before) + pending
        let previous = WordTracker.previousWord(beforeContext: before)
        let cacheKey = "\(previous ?? "")\u{1}\(word)"
        if let cached = letterOddsCache, cached.key == cacheKey { return cached.odds }
        let odds = typing.nextLetterOdds(typed: word, previous: previous)
        letterOddsCache = (cacheKey, odds)
        return odds
    }


    func kbGlideAllowed() -> Bool {
        inlineTarget == nil && !isSecureField && typingPolicy.contains(.suggestions)
    }

    func kbGlideMoved(_ points: [GlidePoint], layout: GlideDecoder.Layout) -> String? {
        glideDecode(points, layout: layout, limit: 1).first?.word
    }

    /// The lift: the best guess goes in with a space after it, as a tapped
    /// suggestion does, and the other guesses wait in the strip. A word
    /// being typed is finished first, the way the space bar would.
    func kbGlideEnded(_ points: [GlidePoint], layout: GlideDecoder.Layout) {
        let guesses = glideDecode(points, layout: layout, limit: 4).map(\.word)
        guard let word = guesses.first else { return }
        let before = beforeContext
        let typing = WordTracker.currentWord(beforeContext: before)
        if !typing.isEmpty {
            commitCurrentWord()
            hostInsert(" ")
        }
        let previous = typing.isEmpty ? WordTracker.previousWord(beforeContext: before) : typing
        let capitalized = keyboardView.shift == .on
        hostInsert(word + " ")
        lastCorrection = nil
        wordTouches = []
        wordTouchesFor = ""
        let anchor = beforeContext ?? ""
        glide = GlideState(word: word, alternatives: Array(guesses.dropFirst()), anchor: anchor)
        glideStrip = (anchor, Array(guesses.dropFirst()))
        self.typing?.commit(word: word, previous: previous, autoCapitalized: capitalized, policy: typingPolicy)
        TypingStore.shared.scheduleSave()
        syncAutoShift(knownBefore: anchor)
        scheduleCandidates()
        notifyHUD()
    }

    /// The decoder over the base dictionary, once the engine has loaded it.
    private func glideDecoderReady() -> GlideDecoder? {
        if glideDecoder == nil, let base = typing?.base { glideDecoder = GlideDecoder(trie: base) }
        return glideDecoder
    }

    /// The words before the caret, the capitals the board shows, and this
    /// person's own words, for the decoder's language side.
    private func glideDecode(_ points: [GlidePoint], layout: GlideDecoder.Layout, limit: Int) -> [GlideDecoder.Candidate] {
        guard let engine = typing, let decoder = glideDecoderReady() else { return [] }
        let before = beforeContext
        let current = WordTracker.currentWord(beforeContext: before)
        var context = GlideDecoder.Context()
        if current.isEmpty {
            context.previous = WordTracker.previousWord(beforeContext: before)
            context.beforePrevious = WordTracker.wordBeforePrevious(beforeContext: before)
        } else {
            // The glide finishes that word first, so it becomes the previous one.
            context.previous = current
            context.beforePrevious = WordTracker.previousWord(beforeContext: before)
        }
        switch keyboardView.shift {
        case .capsLock: context.capitals = .all
        case .on: context.capitals = .first
        case .off: break
        }
        context.personal = engine.personal
        return decoder.decode(points, layout: layout, context: context, limit: limit)
    }

    /// The glide's other guesses, while the caret is still right after it;
    /// false once anything else happened, and the usual strip takes over.
    private func showGlideStrip() -> Bool {
        guard let strip = glideStrip else { return false }
        guard surface == .none, beforeContext == strip.anchor, !strip.words.isEmpty else {
            glideStrip = nil
            return false
        }
        toolbar.showSuggestions(strip.words.prefix(3).map { .init(text: $0, kind: .word) })
        return true
    }

    /// One backspace right after a glide removes the word and its space and
    /// offers it and the other guesses back; the next backspace is ordinary.
    private func glideBackspace() -> Bool {
        guard let g = glide else { return false }
        glide = nil
        guard g.isCurrent(before: beforeContext) else { return false }
        for _ in 0..<g.deleteCount { hostDelete() }
        let anchor = beforeContext ?? ""
        glideStrip = (anchor, [g.word] + g.alternatives)
        syncAutoShift(knownBefore: anchor)
        scheduleCandidates()
        return true
    }

    /// A tap on another guess swaps the glided word for it.
    private func glideSwap(_ suggestion: GlyfToolbar.Suggestion) -> Bool {
        guard suggestion.kind == .word, let g = glide, g.isCurrent(before: beforeContext) else { return false }
        for _ in 0..<g.deleteCount { hostDelete() }
        hostInsert(suggestion.text + " ")
        let anchor = beforeContext ?? ""
        let others = g.others(after: suggestion.text)
        glide = GlideState(word: suggestion.text, alternatives: others, anchor: anchor)
        glideStrip = (anchor, others)
        typing?.commit(word: suggestion.text, previous: g.previousWord, autoCapitalized: false, policy: typingPolicy)
        TypingStore.shared.scheduleSave()
        syncAutoShift(knownBefore: anchor)
        scheduleCandidates()
        return true
    }

    func kbSpaceHoldIgnited(origin: KeyView) {
        // §5.3: the surface starts rising 60ms after ignition — caused by the
        // ripple, not queued behind it.
        let delay = Glass.reduceMotion ? Glass.Ripple.reducedMotionFlash
                                       : Glass.Ripple.surfaceRiseDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            // Typed text is the intent: act on it straight away. An empty
            // field (or no Full Access, which the bar explains) gets the
            // prompt bar instead.
            let before = self.beforeContext ?? ""
            let after = self.textDocumentProxy.documentContextAfterInput ?? ""
            let typed = (before + after).trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty, self.hasFullAccess, !self.isSecureField {
                self.startAct(before: before, after: after)
            } else {
                self.openBar(autoRun: nil)
            }
        }
    }

    // MARK: Act (hold space on what you typed)

    // MARK: Copied-text strip

    /// Offers a recent copy above the toolbar — without reading it: only the
    /// user's tap reads the pasteboard (§ paste-prompt rule).
    /// Kept as the one place that reacts to a fresh copy: the offer now
    /// lives in the strip as a chip, so there is never a second row.
    private func refreshClipStrip(animated: Bool) {
        updateCandidates()
    }

    private func removeClipStrip() {
        clipStrip?.removeFromSuperview()
        clipStrip = nil
        applySurfaceLayout(animated: true)
    }

    /// Spends the retry on a failed run; true when the run is being tried again.
    private func retryAct(after message: String) -> Bool {
        guard actRetryBudget > 0, surface == .act else { return false }
        actRetryBudget -= 1
        log.log("GLYF_RUN retry after: \(message, privacy: .public)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.surface == .act else { return }
            self.runAct()
        }
        return true
    }

    private func startAct(clipboard text: String) {
        Funnel.mark("first_ai")
        actSkill = nil
        actSkillTitle = nil
        actVars = [:]
        actIntent = nil
        actInput = ("", "") // a copied text is acted on, never deleted from the field
        actRunInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
        actAccepted = false
        actRetryBudget = 1
        setSurface(.act)
        runAct()
    }

    private func startAct(before: String, after: String, intent: String? = nil) {
        Funnel.mark("first_ai")
        actSkill = nil
        actSkillTitle = nil
        actVars = [:]
        actIntent = intent
        actInput = (before, after)
        actRunInput = (before + after).trimmingCharacters(in: .whitespacesAndNewlines)
        actAccepted = false
        actRetryBudget = 1
        setSurface(.act)
        runAct()
    }

    /// A bound letter held → its skill runs as a HUD: the skill's name over
    /// the letter's keycap while it works, then the answer with ↻ Copy Insert.
    private func startSkill(glyfId: String, letter: String) {
        Funnel.mark("first_ai")
        guard !isSecureField else { return } // §11.9: no AI in secure fields
        guard hasFullAccess else { openBar(autoRun: glyfId); return } // the bar explains Full Access
        let input = collectBarInput()
        actSkill = (glyfId, letter)
        actSkillTitle = nil
        actVars = [:]
        actRunInput = input.text
        actRetryBudget = 1
        // Field text is swapped on Insert; clipboard or empty input only inserts.
        actInput = input.source == "field"
            ? (beforeContext ?? "", input.after) : ("", "")
        actAccepted = false
        setSurface(.act)
        runAct()
    }

    private func runAct() {
        guard let act else { return }
        actTask?.cancel()
        actHasResult = false
        if let skill = actSkill {
            let title = actSkillTitle ?? GlyfCatalog.title(for: skill.glyfId)
            act.showWorking(intent: actRunInput, title: title, keyLetter: skill.letter)
            let vars = actVars   // BackendClient adds the two languages for glyf.translate
            var streamed = ""
            actTask = BackendClient.shared.run(
                glyfId: skill.glyfId, input: actRunInput, vars: vars,
                onToken: { [weak self] token in
                    guard let self, self.surface == .act else { return }
                    streamed += token
                    self.act?.showStreaming(title: title, text: streamed)
                },
                onDone: { [weak self] text, _ in
                    guard let self, self.surface == .act else { return }
                    self.actHasResult = true
                    self.act?.showResult(title: title, cards: [], text: text, insert: text)
                },
                onError: { [weak self] message in
                    guard let self, self.surface == .act else { return }
                    if self.retryAct(after: message) { return }
                    self.act?.showFailure(message)
                })
            return
        }
        // A sum, a conversion, money at the rates in hand, the time or the
        // date: answered here at once, no server and no run ("2+5" held for
        // a moment went to the server and back).
        if actIntent == nil || actIntent == "answer",
           let local = Smart.instantAnswer(actRunInput, rates: RatesStore.shared.snapshot(),
                                           indianGrouping: (SettingsStore.current.region ?? "IN") == "IN") {
            actHasResult = true
            let card = BackendClient.SearchCard(kind: "answer", id: "local", title: local.title, url: "",
                                                say: local.say, value: local.value, sub: local.sub, art: "calc")
            act.showResult(title: local.title, cards: [card], text: nil, insert: local.say)
            return
        }
        act.showWorking(intent: actRunInput)
        // Versions show one by one as the model finishes each, and written
        // text as it comes: the first row is up well before the last.
        var written = ""
        actTask = BackendClient.shared.runAct(text: actRunInput, intent: actIntent,
                                              onOption: { [weak self] option in
            guard let self, self.surface == .act else { return }
            self.act?.addOption(option)
        }, onText: { [weak self] t in
            guard let self, self.surface == .act else { return }
            written += t
            let shown = written.trimmingCharacters(in: .whitespacesAndNewlines)
            if !shown.isEmpty { self.act?.showStreaming(title: self.actRunInput, text: shown) }
        }, onReset: { [weak self] in
            guard let self, self.surface == .act else { return }
            written = ""
            self.act?.showWorking(intent: self.actRunInput)
        }, onResult: { [weak self] result in
            guard let self, self.surface == .act else { return }
            self.actHasResult = true
            if let options = result.options, !options.isEmpty {
                self.act?.showOptions(options)
                return
            }
            self.act?.showResult(title: result.title ?? "", cards: result.cards ?? [],
                                 text: result.text, insert: result.insert ?? result.text ?? "")
        }, onError: { [weak self] message in
            guard let self, self.surface == .act else { return }
            if self.retryAct(after: message) { return }
            self.act?.showFailure(message)
        })
    }

    func kbBoundKeyIgnited(keyId: String, glyfId: String, origin: KeyView) {
        let delay = Glass.reduceMotion ? Glass.Ripple.reducedMotionFlash
                                       : Glass.Ripple.surfaceRiseDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.runBinding(glyfId, letter: keyId)
        }
    }

    /// What a bound key does: held on the keys, or tapped in My glyfs.
    private func runBinding(_ glyfId: String, letter: String) {
        // A key bound to a free tool (the Vault) works on every plan; one
        // bound to a Plus tool shows the Plus card instead of doing nothing.
        let tool = Entitlements.bindingTool(glyfId)
        if !Entitlements.allows(tool) { setSurface(.locked(tool)); return }
        switch glyfId {
        case "surface:translate-hud":
            // Holding T opens Translate (Gboard's card since 16 Dec).
            setSurface(surface == .translate ? .none : .translate)
        case "surface:tones":
            setSurface(.none)
            showTonesPopup()
        case "connector:meet":
            setSurface(.none)
            insertMeetLink()
        case let id where id.hasPrefix("surface:"):
            // Other "surface:" bindings open shell screens (M4: S → vault);
            // from My glyfs the open menu goes there, with its way back.
            if surface != .shell { setSurface(.shell) }
            shell?.push(String(id.dropFirst("surface:".count)))
        case let id where id.hasPrefix("connector:"):
            // §6.12 C — the ConnectorSurface picker.
            setSurface(.connector(String(id.dropFirst("connector:".count))))
        default:
            startSkill(glyfId: glyfId, letter: letter)
        }
    }

    /// The search tabs and translate, opened from a recommended action with
    /// what the model read filled in (AIAction).
    private func openRecommended(_ tool: String, query: String) {
        switch tool {
        case "translate":
            setSurface(.translate)
            translatePanel?.translate(into: query)
        default:
            let tab: SearchSurface.Tab = tool == "youtube" ? .youtube : tool == "shorts" ? .shorts
                : tool == "maps" ? .maps : .web
            setSurface(.search)
            search?.run(query: query, on: tab)
        }
    }

    /// A fresh Google Meet link, straight into the message (the Meet key and
    /// the "Add a Meet link" chip).
    private func insertMeetLink() {
        CallLink.make { [weak self] url, note in
            guard let self else { return }
            if let url {
                self.hostInsert(Self.spaced("Join me on a call: \(url)", after: self.beforeContext))
                self.syncAutoShift()
                self.updateCandidates()
            } else if let note {
                KeyboardToast.show(in: self.content, text: note)
            }
        }
    }

    /// Remembers each sentence the person finishes or sends, for
    /// PhraseMemory: a sentence ending in . ! ? and a space, or the field
    /// emptied after a message (sent). Never where learning is off.
    private func notePhrases(_ before: String) {
        defer { phraseSeen = before }
        guard before != phraseSeen, typingPolicy.contains(.learning) else { return }
        if let ended = PhraseMemory.endedSentence(in: before), !phraseSeen.hasSuffix(ended + " "), before.count > phraseSeen.count {
            PhraseMemoryStore.shared.record(ended)
        } else if before.isEmpty, phraseSeen.count >= 15,
                  (textDocumentProxy.documentContextAfterInput ?? "").isEmpty,
                  !phraseSeen.hasSuffix(" ") || PhraseMemory.endedSentence(in: phraseSeen) == nil {
            PhraseMemoryStore.shared.record(PhraseMemory.lastSentence(of: phraseSeen))
        }
    }

    func kbTextInteraction() {}

    // MARK: Bar

    /// Ask Glyf. A tool that already knows what to run (translate, a tone)
    /// goes straight to the act panel; without Full Access the bar says how
    /// to get it.
    private func openBar(autoRun: String?, vars: [String: String] = [:]) {
        guard !isSecureField else { return } // §11.9: no AI in secure fields
        let input = collectBarInput()
        if let glyfId = autoRun, hasFullAccess {
            runFromBar(glyfId: glyfId, vars: vars, title: GlyfCatalog.title(for: glyfId), input: input)
            return
        }
        setSurface(.bar)
        bar?.present(input: input, hasFullAccess: hasFullAccess)
        applySurfaceLayout(animated: true)
    }

    /// A bar run plays out like a held key's skill: working, the answer, and
    /// Insert (which swaps the field text it read; copied text only adds).
    private func runFromBar(glyfId: String, vars: [String: String], title: String,
                            input: GlyfBar.Input) {
        actSkill = (glyfId, nil)
        actSkillTitle = title
        actVars = vars
        actIntent = nil
        actRunInput = input.text
        actRetryBudget = 1
        actInput = input.source == "field"
            ? (beforeContext ?? "", input.after) : ("", "")
        actAccepted = false
        setSurface(.act)
        runAct()
    }

    private func collectBarInput() -> GlyfBar.Input {
        let before = beforeContext ?? ""
        let after = textDocumentProxy.documentContextAfterInput ?? ""
        let field = (before + after).trimmingCharacters(in: .whitespacesAndNewlines)
        if !field.isEmpty {
            return GlyfBar.Input(text: before + after, source: "field",
                                 consumedBefore: before.count, after: after)
        }
        if hasFullAccess {
            if let clip = ClipboardStore.load().first?.text, !clip.isEmpty {
                return GlyfBar.Input(text: clip, source: "clipboard", consumedBefore: 0)
            }
        }
        return GlyfBar.Input(text: "", source: "empty", consumedBefore: 0)
    }
}

// MARK: - ActSurfaceDelegate

extension GlyfKeyboardViewController: ActSurfaceDelegate {

    func actInsert(_ text: String) {
        recordSkillOutcome(accepted: true)
        // Swap exactly what the run read — both sides of the cursor.
        if let input = actInput {
            if !input.after.isEmpty {
                hostAdjust(byCharacterOffset: input.after.utf16.count)
            }
            for _ in 0..<(input.before.count + input.after.count) {
                hostDelete()
            }
        }
        // Saved details go in on the phone, in place of their stand-ins.
        let text = StandIns.fill(text)
        hostInsert(text)
        glyfWrote = text.trimmingCharacters(in: .whitespacesAndNewlines)
        actInput = nil
        setSurface(.none)
        syncAutoShift()
        updateCandidates()
    }

    func actCopy(_ text: String) {
        guard hasFullAccess else { return }
        recordSkillOutcome(accepted: true)
        let text = StandIns.fill(text)
        UIPasteboard.general.string = text
        _ = ClipboardStore.inserting(text, into: ClipboardStore.load(), now: Date())
            .map(ClipboardStore.save)
    }

    func actRetry() { runAct() }

    func actRetryAvailable(_ available: Bool) {
        guard surface == .act, Glass.solidLook else { return }
        toolbar.setPanelAction(symbol: "arrow.clockwise", label: "Try again",
                               handler: available ? { [weak self] in self?.actRetry() } : nil)
    }

    func actReportAvailable(_ available: Bool) {
        guard surface == .act, Glass.solidLook else { return }
        toolbar.setPanelReport(handler: available ? { [weak self] in self?.actReport() } : nil)
    }

    /// Google Play's AI-Generated Content policy: an AI result can be flagged
    /// without leaving the app. One tap sends what the panel shows, and says so.
    func actReport() {
        guard let act, let result = act.reportableText else { return }
        let feature = actSkill?.glyfId ?? actIntent ?? "act"
        BackendClient.shared.report(feature: feature, result: result) { [weak self] ok in
            guard let self, let act = self.act else { return }
            KeyboardToast.show(in: act, text: ok ? "Reported. Thanks for telling us."
                                                 : "Couldn't send the report. Try again in a moment.")
        }
    }

    func actOpen(_ url: URL) {
        HostAppOpener.open(url, from: self) { _ in }
    }

    func actClosed() {
        // §6.15: a skill result the user walked away from is a "discard".
        if actHasResult, !actAccepted { recordSkillOutcome(accepted: false) }
        actInput = nil
        setSurface(.none)
    }

    /// §6.15 tone learning, once per result — same signal the bar recorded.
    private func recordSkillOutcome(accepted: Bool) {
        guard let skill = actSkill, !actAccepted else { return }
        ToneProfile.record(glyfId: skill.glyfId, accepted: accepted)
        if accepted { actAccepted = true }
    }
}

// MARK: - ClipboardPanelDelegate

extension GlyfKeyboardViewController: ClipboardPanelDelegate {
    func clipboardPanelClosed() { setSurface(.none) }

    func clipboardPanelPaste(_ text: String) {
        setSurface(.none)
        // A copy is its own piece of text: it never glues onto the word
        // before it ("10.8QvS…").
        hostInsert(Self.spaced(text, after: beforeContext))
        updateCandidates()
    }

    /// The system paste button handed content over. Reaching the clipboard
    /// this way is the ONE route iOS does not put a banner in front of: the
    /// tap IS the permission, so there is nothing to approve afterwards.
    /// Everywhere else, reading `UIPasteboard.general.string` asks again each
    /// time the copy changes — which is what made Glyf feel like it was
    /// forever begging.
    func acceptPasted(_ providers: [NSItemProvider]) {
        guard let provider = providers.first else { return }
        if provider.canLoadObject(ofClass: String.self) {
            _ = provider.loadObject(ofClass: String.self) { [weak self] value, _ in
                guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return }
                DispatchQueue.main.async {
                    guard let self else { return }
                    // Shorten link's Paste fills its box, not the message.
                    if self.surface == .shorten, let sp = self.shortenPanel {
                        sp.pasted(value)
                        return
                    }
                    self.setSurface(.none)
                    ClipContext.markDone()
                    self.remember(copied: value)
                    self.hostInsert(Self.spaced(value, after: self.beforeContext))
                    self.updateCandidates()
                }
            }
            return
        }
        // An image cannot go into a host text box from any keyboard (the proxy
        // types text and nothing else), so it goes where it CAN be used again:
        // the vault, which is ours to draw.
        if provider.canLoadObject(ofClass: UIImage.self) {
            _ = provider.loadObject(ofClass: UIImage.self) { [weak self] value, _ in
                guard let image = value as? UIImage else { return }
                DispatchQueue.main.async { self?.keepImage(image) }
            }
        }
    }

    /// Saves a pasted or picked image into the vault and says where it went.
    func keepImage(_ image: UIImage, label: String = "Image") {
        // JPEG at 0.85: a screenshot keeps its text crisp and a photo lands
        // well under the cap, where the original PNG often would not.
        guard let data = image.jpegData(compressionQuality: 0.85) else {
            KeyboardToast.show(in: content, text: "Could not read that image")
            return
        }
        if let why = VaultStore.shared.addImage(data: data, label: label) {
            KeyboardToast.show(in: content, text: why)
            return
        }
        KeyboardToast.show(in: content, text: "Saved to vault")
        shell?.render()
    }

    func clipboardPanelSavedToVault(refusal: String?) {
        KeyboardToast.show(in: content, text: refusal ?? "Saved to vault")
    }

    func clipboardPanelCopiedImage() {
        setSurface(.none)
        // iOS lets no keyboard put an image in a text box: it is on the
        // clipboard, one hold of the box away. No toast for a copy (Arpit,
        // 2026-11-06: "you should not show toast for any clipboard thing").
    }

}

// MARK: - ClipContextStripDelegate

extension GlyfKeyboardViewController: ClipContextStripDelegate {

    func clipStripRead() {
        // The user's tap is the intent that may surface Apple's paste prompt.
        // (The Paste button beside this label goes through UIPasteControl and
        // never prompts; this path is the fallback for the rest of the strip.)
        ClipboardStore.readCopy { [weak self] text in
            guard let self else { return }
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                ClipContext.markDone()
                self.removeClipStrip()
                return
            }
            self.remember(copied: text)
            self.clipStrip?.show(text: text)
        }
    }

    /// Everything that arrives from the pasteboard lands in history first, so
    /// "what I copied earlier" is there even after the copy itself is gone.
    private func remember(copied text: String) {
        _ = ClipboardStore.inserting(text, into: ClipboardStore.load(), now: Date())
            .map(ClipboardStore.save)
    }

    func clipStripPaste() {
        ClipboardStore.readCopy { [weak self] text in
            guard let self else { return }
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                ClipContext.markDone()
                self.removeClipStrip()
                return
            }
            self.pasteFromStrip(text)
        }
    }

    private func pasteFromStrip(_ text: String) {
        remember(copied: text)
        ClipContext.markDone()
        removeClipStrip()
        hostInsert(text)
        updateCandidates()
    }

    func clipStripAct(_ text: String) {
        // A password or a card number never goes to the AI.
        if SecretScanner.scan(text) != .clean || ClipboardStore.load().first(where: { $0.text == text })?.sensitive == true { return }
        ClipContext.markDone()
        clipStrip?.removeFromSuperview()
        clipStrip = nil
        startAct(clipboard: text)
    }

    func clipStripDismissed() {
        ClipContext.markDone()
        removeClipStrip()
    }
}

// MARK: - ToolbarDelegate

extension GlyfKeyboardViewController: ToolbarDelegate {

    func toolbarGlyfTapped() {
        setSurface(surface == .shell ? .none : .shell)
    }

    func toolbarItemTapped(_ id: String) {
        openTool(id)
    }

    /// Every tool opens the same way from the strip and from the g menu. A
    /// strip or route that still says Emoji, Keys or Shorthand opens what
    /// took them in: GIFs, My glyfs and the vault.
    private func openTool(_ requested: String) {
        let id = GlyfSettings.Toolbar.canonical(requested)
        // A Plus tool on the free plan shows the paywall card (Arpit,
        // 2026-12-13: "all paid features with showing a paywall").
        let tool = id.hasPrefix("pay:") ? "pay" : id
        if !Entitlements.allows(tool) {
            setSurface(.locked(tool))
            return
        }
        switch id {
        case "search": setSurface(.search)
        case "clipboard": setSurface(.clipboard)
        // The emoji board opens on Emoji from its own key; from the menu it
        // opens on GIFs, with Stickers beside it.
        case "gifs":
            setSurface(.emoji)
            emoji?.setMode(.gifs, animated: false)
        // Rewrite is the website's list of versions for what is typed; with
        // nothing typed there is nothing to rewrite, so it asks instead.
        case "rewrite":
            let before = beforeContext ?? ""
            let after = textDocumentProxy.documentContextAfterInput ?? ""
            if (before + after).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                setSurface(.none); openBar(autoRun: nil)
            } else {
                startAct(before: before, after: after, intent: "rewrite")
            }
        case "translate": setSurface(.translate)
        case "dictation": setSurface(.none); voiceTapped()
        case "ask": setSurface(.none); openBar(autoRun: nil)
        // Paying is signed in the app's wallet, never in the keyboard.
        // Paying stays in the keyboard; only the signature is Phantom's.
        case "pay" where UpiPaySurface.available:
            // India: UPI first, crypto one tap away (2026-12-13).
            setSurface(.upi)
        case "pay", "pay:crypto":
            openCryptoPay()
        case "calculator": setSurface(.calculator)
        case "crypto":
            if surface != .shell { setSurface(.shell) }
            shell?.push("crypto")
        case "calendar": setSurface(.connector("calendar"))
        case "games": setSurface(.games)
        case LinkShortener.toolID:
            shortenLink(fromMenu: true)
        case "share":
            // A keyboard shares by typing: the link goes into the chat.
            setSurface(.none)
            textDocumentProxy.insertText(ShareGlyf.text(before: beforeContext ?? ""))
        case "vault", "glyfs", "settings", "tempmail", "style":
            if id == "style" {
                let picked = textDocumentProxy.selectedText ?? ""
                GlyfShell.styleSample = picked.isEmpty ? (beforeContext ?? "") : picked
            }
            if surface != .shell { setSurface(.shell) }
            shell?.push(id)
        default: break
        }
    }

    func toolbarItemLongPressed(_ id: String) {
        // Superseded by the drag gesture; kept so a plain hold with no drag
        // still opens the place where the strip is edited by hand.
        setSurface(.shell)
        shell?.push(id == "settings" ? "settings" : "toolbar")
    }

    // MARK: Strip customising (hold a tool, drag it)

    func toolbarItemDragBegan(_ id: String, at windowPoint: CGPoint) {
        beginToolDrag(id: id, icon: GlyfToolbar.icons[id] ?? "square", at: windowPoint)
    }

    func toolbarItemDragMoved(to windowPoint: CGPoint) {
        moveToolDrag(to: windowPoint)
        // Over the g menu's grid, the tiles open a slot where it would land.
        if let id = draggingToolId, shellAtMenu {
            shell?.stripToolHovered(id, at: toolbarContains(windowPoint) ? nil : windowPoint)
        }
    }

    func toolbarItemDragEnded(_ id: String, at windowPoint: CGPoint) {
        if toolbarContains(windowPoint) {
            shell?.stripToolHovered(id, at: nil)
            endToolDrag()
            SettingsStore.update { s in
                s.toolbarOrder.removeAll { $0 == id }
                let idx = min(max(0, toolbar.dropIndex(for: toolbar.convert(windowPoint, from: nil))),
                              s.toolbarOrder.count)
                s.toolbarOrder.insert(id, at: idx)
                s.toolbarHidden.removeAll { $0 == id }
            }
            toolbar.reloadItems()
            return
        }
        // Arpit, 2026-10-06: "when i drag the icon from top strip into below
        // area, it should come in the below area not disaaper, it should move
        // from up to down". Let go over the g menu's grid, it lands in the
        // slot it opened there and the strip closes behind it; anywhere else
        // it goes back to its place.
        if shellAtMenu, let shell, let slot = shell.landStripTool(id, at: windowPoint) {
            SettingsStore.update { s in
                if !s.toolbarHidden.contains(id) { s.toolbarHidden.append(id) }
                s.toolbarOrder.removeAll { $0 == id }
                s.toolbarOrder.append(id)
            }
            toolbar.removeItem(id)
            shell.revealTile(id)
            settleToolDrag(into: slot)
        } else {
            shell?.stripToolHovered(id, at: nil)
            toolbar.settleItem(id)
            settleToolDrag(into: toolbar.itemFrame(id).map {
                CGRect(x: $0.midX - 22, y: $0.midY - 22, width: 44, height: 44)
            })
        }
    }

    func shellTileDragBegan(_ id: String, icon: String, at windowPoint: CGPoint) {
        beginToolDrag(id: id, icon: GlyfToolbar.icons[id] ?? icon, at: windowPoint)
    }

    func shellTileDragMoved(to windowPoint: CGPoint) { moveToolDrag(to: windowPoint) }

    func shellTileDragEnded(at windowPoint: CGPoint) {
        guard let id = draggingToolId else { return }
        let inStrip = toolbarContains(windowPoint)
        endToolDrag()
        guard inStrip else { return }
        SettingsStore.update { s in
            s.toolbarHidden.removeAll { $0 == id }
            s.toolbarOrder.removeAll { $0 == id }
            let idx = min(max(0, toolbar.dropIndex(for: toolbar.convert(windowPoint, from: nil))),
                          s.toolbarOrder.count)
            s.toolbarOrder.insert(id, at: idx)
        }
        toolbar.reloadItems()
        setSurface(.none)
        KeyboardToast.show(in: content, text: "Added to the strip")
    }

    private func beginToolDrag(id: String, icon: String, at windowPoint: CGPoint) {
        draggingToolId = id
        let ghost = UIImageView(image: UIImage(systemName: icon))
        ghost.preferredSymbolConfiguration = .init(pointSize: 22, weight: .regular)
        ghost.tintColor = Glass.textPrimary
        ghost.contentMode = .center
        ghost.backgroundColor = Glass.surfaceCard
        ghost.layer.cornerRadius = 12
        ghost.layer.cornerCurve = .continuous
        ghost.layer.shadowColor = UIColor.black.cgColor
        ghost.layer.shadowOpacity = 0.18
        ghost.layer.shadowRadius = 8
        ghost.layer.shadowOffset = CGSize(width: 0, height: 3)
        ghost.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        ghost.center = content.convert(windowPoint, from: nil)
        content.addSubview(ghost)
        dragGhost = ghost
        moveToolDrag(to: windowPoint)
    }

    private func moveToolDrag(to windowPoint: CGPoint) {
        dragGhost?.center = content.convert(windowPoint, from: nil)
        toolbar.showDropMarker(at: toolbarContains(windowPoint)
                               ? toolbar.convert(windowPoint, from: nil) : nil)
    }

    private func endToolDrag() {
        dragGhost?.removeFromSuperview()
        dragGhost = nil
        draggingToolId = nil
        toolbar.showDropMarker(at: nil)
    }

    /// The ghost settles on where the tool now lives (`target`, in window
    /// coordinates), fading into it; with nowhere to go it just goes.
    private func settleToolDrag(into target: CGRect?) {
        let ghost = dragGhost
        dragGhost = nil
        endToolDrag()
        guard let ghost else { return }
        guard let target, !Glass.reduceMotion else { return ghost.removeFromSuperview() }
        let to = content.convert(target, from: nil)
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseInOut]) {
            ghost.bounds.size = to.size
            ghost.center = CGPoint(x: to.midX, y: to.midY)
            ghost.alpha = 0
        } completion: { _ in
            ghost.removeFromSuperview()
        }
    }

    private func toolbarContains(_ windowPoint: CGPoint) -> Bool {
        let p = toolbar.convert(windowPoint, from: nil)
        return toolbar.bounds.insetBy(dx: -8, dy: -10).contains(p)
    }

    /// The strip's close button: whatever panel is open goes away.
    func toolbarBackTapped() {
        shell?.back()
    }

    func toolbarCloseTapped() {
        setSurface(.none)
    }

    /// The ✕ on a clipboard chip. The copy is not wanted here, so it is
    /// marked done and never offered again — it is still in the clipboard
    /// panel if it turns out it was wanted after all.
    func toolbarSmartDismissed() {
        // A 10 s cooldown; this chip comes again once the text changes
        // (docs/STRIP-POLICY.md).
        if let chip = toolbar.smartChip {
            stripPolicy.dismissed(Self.policyKind(chip), id: Self.policyID(chip),
                                  now: Date().timeIntervalSince1970)
        }
        if case .tempMail? = toolbar.smartChip {
            // Each mail's chip shows once: put away, it is gone.
            mailChip = nil
            toolbar.showSmart(nil)
            updateCandidates()
            return
        }
        if toolbar.smartIsPaste {
            ClipContext.markDone()
            // The paste probe keeps its copy for a second: forget it too, or
            // the chip comes straight back until the next key.
            cachedPaste = nil
            lastClipProbe = 0
        }
        suggestedChip = nil
        suggestedFor = ""
        toolbar.showSmart(nil)
        updateCandidates()
    }

    func toolbarSmartTapped(_ chip: Smart.Chip) {
        noteChipUsed(chip)
        Funnel.mark("first_answer")
        switch chip {
        case .tempMail(let id, _, let code):
            mailChip = nil
            toolbar.showSmart(nil)
            if let code {
                // Only the code: that is what the field is waiting for.
                hostInsert(code)
                syncAutoShift()
                updateCandidates()
            } else {
                // No code: the panel, on that mail.
                TempMailWatcher.shared.openedId = id
                setSurface(.shell)
                shell?.push("tempmail")
                shell?.push("tempmail:mail")
            }
            return
        case .tempAddress:
            toolbar.showSmart(nil)
            useTempAddress()
            return
        case .convert(let c) where c.request != nil:
            // A bill split's card: its tap is its one answer; Request is beside it.
            toolbarSmartChoiceTapped(chip, index: 0)
            return
        case .details, .convert:
            // Its parts are the actions (toolbarSmartChoiceTapped).
            return
        default:
            break
        }
        if case .action(_, _, "pdfReady") = chip {
            toolbar.showSmart(nil)
            return
        }
        // A line the strip says ("Add a wallet in Glyf to get paid"): read, put away.
        if case .action(_, _, "note") = chip {
            toolbar.showSmart(nil)
            return
        }
        if case .action(_, let query, let intent) = chip, intent.hasPrefix("near:") {
            suggestedChip = nil
            suggestedFor = ""
            let params = [String: String](chipQuery: query)
            switch intent {
            case "near:request":
                if let ask = PayAsk(params: params) { requestPayLink(ask) } else { toolbar.showSmart(nil) }
            case "near:pot", "near:pot.pay":
                toolbar.showSmart(nil)
                if let ask = PotAsk(params: params, pay: intent == "near:pot.pay") { openPot(ask) }
            default:
                toolbar.showSmart(nil)
            }
            return
        }
        if case .action(_, _, "meet") = chip {
            toolbar.showSmart(nil)
            insertMeetLink()
            return
        }
        if case .action(_, _, "shorten") = chip {
            toolbar.showSmart(nil)
            shortenLink(fromMenu: false)
            return
        }
        if case .action(_, _, "shareglyf") = chip {
            toolbar.showSmart(nil)
            textDocumentProxy.insertText(ShareGlyf.chipText(before: beforeContext ?? ""))
            return
        }
        if case .action(_, let query, let intent) = chip, intent == "upi" || intent == "upiqr" {
            toolbar.showSmart(nil)
            payCopiedUpi(query: query, fromQR: intent == "upiqr")
            return
        }
        if case .action(_, let query, let intent) = chip, intent.hasPrefix("open:") {
            // A recommended action: its tool, opened with the values in it.
            suggestedChip = nil
            suggestedFor = ""
            toolbar.showSmart(nil)
            openRecommended(String(intent.dropFirst("open:".count)), query: query)
            return
        }
        if case .action(_, _, let intent) = chip {
            suggestedChip = nil
            suggestedFor = ""
            toolbar.showSmart(nil)
            // The chip is about what was typed: act on that sentence, the way
            // holding space does, and do what the chip said. Re-reading a
            // rewritten query could land somewhere else (a Google link for
            // "Tidy this up").
            startAct(before: beforeContext ?? "",
                     after: textDocumentProxy.documentContextAfterInput ?? "",
                     intent: intent)
            return
        }
        if case .booking(let link) = chip {
            // Their page, with the person's own details ready to book.
            toolbar.showSmart(nil)
            setSurface(.connector("calendar"))
            calendarView?.openBooking(link: link)
            return
        }
        if case .event(let plan) = chip {
            // Nothing is typed: the plan becomes a New Event to check and add.
            toolbar.showSmart(nil)
            setSurface(.connector("calendar"))
            calendarView?.compose(plan: plan)
            return
        }
        switch chip {
        case .pay(_, _, _, let copied?), .buy(_, _, _, let copied?):
            // A copied address pastes, like any copy; Send or Buy is the
            // button beside it.
            ClipContext.markDone()
            hostInsert(Self.spaced(copied, after: beforeContext))
            toolbar.showSmart(nil)
            updateCandidates()
            return
        case .pay, .buy, .trade:
            toolbarSmartExtraTapped(chip)
            return
        default:
            break
        }
        if case .paste(let text) = chip {
            // History's copy types straight out; the placeholder means we do
            // not have the text yet, so the tap is the intent that reads it.
            ClipContext.markDone()
            if text == "Tap to paste what you copied" {
                ClipboardStore.readCopy { [weak self] read in
                    guard let self else { return }
                    guard let read, !read.isEmpty else {
                        self.toolbar.showSmart(nil)
                        return
                    }
                    self.remember(copied: read)
                    self.hostInsert(Self.spaced(read, after: self.beforeContext))
                    self.toolbar.showSmart(nil)
                    // The shift the empty field had is not the one after
                    // "…share it." (it stayed on, 2026-10-14).
                    self.syncAutoShift()
                    self.updateCandidates()
                }
                return
            } else {
                hostInsert(Self.spaced(text, after: beforeContext))
            }
        } else if case .vault(let f) = chip {
            // After "email" or "my number is", with a space between.
            hostInsert(Self.spaced(f.value, after: beforeContext))
        } else {
            hostInsert(chip.insert)
        }
        toolbar.showSmart(nil)
        syncAutoShift()
        updateCandidates()
    }

    func toolbarSuggestionTapped(_ suggestion: GlyfToolbar.Suggestion) {
        // Another guess for the word a glide just put in replaces it.
        if glideSwap(suggestion) { return }
        let before = beforeContext
        let word = WordTracker.currentWord(beforeContext: before)
        let previous = WordTracker.previousWord(beforeContext: before)
        let policy = typingPolicy
        switch suggestion.kind {
        case .undo:
            undoLastCorrection()
        case .literal:
            // Exactly what they typed, on purpose: keep it and never fix it.
            typing?.keep(word)
            typing?.commit(word: word, previous: previous, autoCapitalized: false, policy: policy)
            hostInsert(" ")
        case .correction, .word:
            if !word.isEmpty { replaceCurrentWord(with: suggestion.text) }
            hostInsert(word.isEmpty ? suggestion.text + " " : " ")
            typing?.commit(word: suggestion.text, previous: previous, autoCapitalized: false, policy: policy)
        case .emoji:
            // After the word, with a space on each side: "happy birthday 🎂 ".
            if !word.isEmpty { typing?.commit(word: word, previous: previous, autoCapitalized: false, policy: policy) }
            hostInsert((word.isEmpty ? "" : " ") + suggestion.text + " ")
        }
        TypingStore.shared.scheduleSave()
        wordTouches = []
        wordTouchesFor = ""
        syncAutoShift()
        updateCandidates()
    }

    /// Send and Buy stay in the keyboard: the chip opens the pay strip over
    /// the keys, and only the signature leaves for Phantom (through the app,
    /// the one hop iOS allows). A copy that was used this way must not bring
    /// its chip back on every empty field until something else is copied.
    /// The tour still practises on the app's sheet, never for real.
    /// The Base share a price chip names ("1 AAPL = $342.37"), if any.
    static func baseShare(_ shown: String) -> String? {
        let parts = shown.split(separator: " ")
        return parts.count > 1 ? TradeIntent.baseStock(String(parts[1])) : nil
    }

    func toolbarSmartExtraTapped(_ chip: Smart.Chip) {
        noteChipUsed(chip)
        switch chip {
        case .convert(let c) where c.request != nil:
            // "$22.50 each" · Request: a pay link for the bill, in the chat.
            if let ask = c.request { requestPayLink(ask) }
            return
        case .paste(let text) where TextPDF.offers(text):
            // A long copy as a PDF on the clipboard: the person pastes it in
            // the message box (a keyboard can't insert a file).
            ClipContext.markDone()
            cachedPaste = nil
            let ok = TextPDF.copy(text)
            toolbar.showSmart(ok ? .action(label: "PDF ready to paste", query: "", intent: "pdfReady") : nil)
            return
        case .pay(let address, let amount, let token, _):
            ClipContext.markDone()
            cachedPaste = nil
            if tourStep != nil {
                var query = ["to": address]
                if let amount { query["amount"] = amount }
                if let token { query["token"] = token }
                openApp(path: "wallet", query: query)
                toolbar.showSmart(nil)
                return
            }
            pendingPay = .send(to: address, amount: amount, token: token)
        case .buy(let mint, let symbol, let price, _):
            ClipContext.markDone()
            cachedPaste = nil
            pendingPay = .buy(mint: mint, symbol: symbol, price: price)
        case .money(let shown, _, let mint?):
            // "1 SOL = $121.39": Chart opens CoinGecko's card for the ticker,
            // with Buy and Sell under the line.
            let parts = shown.split(separator: " ")
            pendingMarket = (mint, parts.count > 1 ? String(parts[1]) : "", parts.count > 3 ? String(parts[3]) : nil)
            setSurface(.market)
            return
        case .trade(let t):
            openTradePanel(t)
            return
        default:
            return
        }
        setSurface(.pay)
    }

    /// One part of a details chip: a saved detail types itself, as its own
    /// chip would; Temp mail types a temp address.
    func toolbarSmartChoiceTapped(_ chip: Smart.Chip, index: Int) {
        noteChipUsed(chip)
        Funnel.mark("first_answer")
        if case .convert(let c) = chip {
            guard index < c.results.count else { return }
            let text = c.insert(index)
            switch c.how(index) {
            case .bracket:
                // "10 inch" → "10 inch (25.4 cm)": the answer after what was typed.
                hostInsert(Smart.conversionInsert(text, before: beforeContext))
            case .after:
                // A link after the number, or a piece of what was copied (the
                // copy is then used, as a paste uses it).
                hostInsert(Self.spaced(text, after: beforeContext))
                if c.source.isEmpty {
                    ClipContext.markDone()
                    cachedPaste = nil
                    lastClipProbe = 0
                }
            case .replace:
                // ";date" → the date: what was typed goes, the answer stays.
                let before = beforeContext ?? ""
                let space = before.hasSuffix(" ") ? " " : ""
                if !c.source.isEmpty, (before.hasSuffix(c.source) || before.hasSuffix(c.source + " ")) {
                    for _ in 0..<(c.source.count + space.count) { hostDelete() }
                    hostInsert(text + space)
                } else {
                    hostInsert(Self.spaced(text, after: beforeContext))
                }
            }
            // A coin, a die or a pick that was used: the next one is a new draw.
            Smart.luck = UInt64.random(in: 1...UInt64.max)
            toolbar.showSmart(nil)
            updateCandidates()
            return
        }
        guard case .details(let fields, let temp, let typed) = chip else { return }
        if index < fields.count, !typed.isEmpty {
            // Its start is typed already: the whole detail takes its place.
            for _ in typed { hostDelete() }
            hostInsert(fields[index].value)
            toolbar.showSmart(nil)
            updateCandidates()
        } else if index < fields.count {
            toolbarSmartTapped(.vault(field: fields[index]))
        } else if temp {
            toolbar.showSmart(nil)
            useTempAddress()
        }
    }

    /// An email field's temp address: the live one, or a new one, typed in
    /// and watched from now.
    private func useTempAddress() {
        let watcher = TempMailWatcher.shared
        // After "email", with a space between, as a saved one goes in.
        if let live = watcher.address {
            hostInsert(Self.spaced(live, after: beforeContext))
            watcher.restartWatch()
            updateCandidates()
            return
        }
        watcher.create { [weak self] address in
            guard let self, let address else { return }
            self.hostInsert(Self.spaced(address, after: self.beforeContext))
            self.updateCandidates()
        }
    }

    /// glyf://open?path=… with the path and its query as ONE encoded value,
    /// so "wallet?to=…&amount=5" arrives whole (a bare & cut the amount off).
    private func openApp(path: String, query: [String: String] = [:]) {
        var inner = path
        if !query.isEmpty {
            inner += "?" + query.keys.sorted().map { "\($0)=\(Self.urlEncoded(query[$0] ?? ""))" }
                .joined(separator: "&")
        }
        guard let url = URL(string: "glyf://open?path=\(Self.urlEncoded(inner))") else { return }
        HostAppOpener.open(url, from: self) { _ in }
    }

    private static let urlSafe = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    static func urlEncoded(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: urlSafe) ?? s
    }

    // MARK: Dictation (§6.6 path 1: in-app capture + handoff via §7 intents)

    /// On return from the app: insert the finished dictation exactly once.
    /// The keyboard can appear against a DEAD placeholder session while the
    /// host app is still launching — inserts vanish there. So: insert, VERIFY
    /// the document actually took it, and only then consume the handoff
    /// (§7.3 single-use). textDidChange retries when the real session attaches.
    private func deliverPendingResult() {
        guard !deliveryInFlight else { return }
        guard let intent = IntentStore.shared.pendingIntent(),
              intent.kind == "dictation",
              let result = IntentStore.shared.readResult(intentId: intent.id),
              result.status == "success",
              let transcript = result.payload["transcript"], !transcript.isEmpty,
              !isSecureField
        else { return }

        // TAKE-ONCE, INSERT-ONCE. Retries are categorically unsafe: an insert
        // that looks lost may be BUFFERED by a detaching session and flush
        // later, doubling the text. One consume, one insert (§7.3).
        deliveryInFlight = true
        guard IntentStore.shared.takeResultForPending() != nil else {
            deliveryInFlight = false
            return
        }
        hostInsert(transcript)
        log.log("GLYF_DICT delivered chars=\(transcript.count)")
        KeyboardToast.show(in: content, text: "Dictation inserted")
        syncAutoShift()
        updateCandidates()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.deliveryInFlight = false
        }
    }

    // MARK: Voice typing (VoiceLink: the app listens, the keyboard types)

    private var voiceNow: Double { Date().timeIntervalSince1970 }

    /// The style the pill shows, as last picked.
    private var voiceStyle: VoiceLink.Style { VoiceLink.Style.from(SettingsStore.current.voiceStyle) }

    /// The mic: start, stop, or open Glyf to turn listening on.
    func voiceTapped() {
        if isSecureField {
            KeyboardToast.show(in: content, text: "No voice typing in a password field")
            return
        }
        if localVoiceActive {
            voiceDone()
            return
        }
        observeVoice()
        voiceRun += 1
        // Heard here when it can be: no trip into Glyf and no microphone left
        // on between utterances (Arpit, 2026-12-11). Until the permissions
        // are granted, or when the keyboard's microphone can't open, the mic
        // opens Glyf as before.
        log.log("GLYF_VOICE route mic=\(AVAudioApplication.shared.recordPermission.rawValue) speech=\(SFSpeechRecognizer.authorizationStatus().rawValue) ready=\(KeyboardVoice.recognizerReady) broken=\(Self.inKeyboardVoiceBroken)")
        if VoiceLink.hearsInKeyboard(fullAccess: hasFullAccess, broken: Self.inKeyboardVoiceBroken,
                                     permitted: KeyboardVoice.permitted, recognizerReady: KeyboardVoice.recognizerReady) {
            startLocalVoice()
            return
        }
        let state = VoiceLink.readState()
        switch VoiceLink.tapAction(state: state, now: voiceNow, fullAccess: hasFullAccess) {
        case .needsFullAccess:
            showVoicePanel(nil, .notice("Voice typing needs Full Access"))
        case .openApp:
            let u = UUID().uuidString
            voiceOpenedAt = voiceNow
            showVoicePanel(u, .opening)
            // The app Glyf goes back to once listening is on (private API,
            // see HostAppID; off with voiceReturn = false).
            let host = SettingsStore.current.voiceReturn == false ? nil : HostAppID.read(from: self)
            log.log("GLYF_VOICE open app host=\(host ?? "-", privacy: .public)")
            HostAppOpener.open(VoiceLink.openURL(utterance: u, host: host), from: self) { [weak self] strategy in
                guard let self, strategy == .none else { return }
                self.showVoicePanel(nil, .notice("Open Glyf to turn on voice typing"))
            }
        case .start:
            let u = UUID().uuidString
            showVoicePanel(u, .listening(""))
            VoiceLink.send(.init(id: u, verb: .start, at: voiceNow, utterance: u))
        case .stop:
            voiceDone()
        }
    }

    /// The keyboard's own microphone takes this utterance (KeyboardVoice).
    private func startLocalVoice() {
        let u = UUID().uuidString
        let voice = localVoice ?? KeyboardVoice()
        if localVoice == nil {
            voice.attach(to: view)
            localVoice = voice
        }
        let run = voiceRun
        localVoiceActive = true
        localVoiceFinishing = false
        showVoicePanel(u, .listening(""))
        log.log("GLYF_VOICE in-keyboard start")
        voice.onPartial = { [weak self] words in
            guard let self, self.localVoiceActive, run == self.voiceRun else { return }
            self.voicePanel?.show(self.localVoiceFinishing ? .finishing(words) : .listening(words))
        }
        voice.onLevel = { [weak self] level in
            guard let self, self.localVoiceActive, !self.localVoiceFinishing else { return }
            self.voicePanel?.setLevel(level)
        }
        voice.onFinal = { [weak self] text in
            guard let self, self.localVoiceActive, run == self.voiceRun else { return }
            self.localVoiceActive = false
            self.voiceDeliver(text, utterance: u)
        }
        voice.onFailed = { [weak self] reason, fallBack in
            guard let self, self.localVoiceActive, run == self.voiceRun else { return }
            self.localVoiceActive = false
            if fallBack {
                self.log.error("GLYF_VOICE in-keyboard failed (\(reason, privacy: .public)), opening Glyf")
                // A slow first start retries in place next time; only WebKit
                // refusing the microphone (Lockdown Mode, no permission)
                // sends every tap to the app.
                if VoiceLink.refusesInKeyboard(reason: reason) { Self.inKeyboardVoiceBroken = true }
                self.closeVoicePanel(animated: false)
                self.voiceTapped()
            } else {
                self.showVoicePanel(nil, .notice(reason))
            }
        }
        voice.start()
    }

    /// ✓: stop listening; the words go in when the app has the last of them.
    /// ✓ again while a style is rewriting them: in as they were said.
    private func voiceDone() {
        if case .polishing = voicePanel?.mode {
            voicePendingInsert?(nil)
            return
        }
        if localVoiceActive {
            localVoiceFinishing = true
            if case .listening(let words) = voicePanel?.mode { voicePanel?.show(.finishing(words)) }
            voicePanel?.setLevel(0)
            localVoice?.finish()
            return
        }
        let s = VoiceLink.readState()
        let u = voiceUtterance ?? s?.utterance
        VoiceLink.send(.init(id: UUID().uuidString, verb: .stop, at: voiceNow, utterance: u))
        voicePanel?.show(.finishing(VoiceLink.live(s?.partial ?? "")))
    }

    /// ✕: the words are thrown away, whatever stage they are at.
    private func voiceCancel() {
        voiceRun += 1
        voicePendingInsert = nil
        if localVoiceActive {
            localVoiceActive = false
            localVoice?.cancel()
        } else if let mode = voicePanel?.mode {
            switch mode {
            case .listening, .finishing, .opening:
                VoiceLink.send(.init(id: UUID().uuidString, verb: .cancel, at: voiceNow, utterance: voiceUtterance))
            case .polishing, .notice:
                break
            }
        }
        if let u = voiceUtterance { VoiceLink.markTaken(u) }
        closeVoicePanel()
    }

    /// Off screen mid-utterance (sent, dismissed, another app): the words
    /// are thrown away rather than typed later into some other field. On the
    /// way into Glyf (the panel says Opening) the app is about to listen.
    private func voiceKeyboardLeaving() {
        guard let mode = voicePanel?.mode else { return }
        switch mode {
        case .listening, .finishing, .polishing:
            voiceCancel()
        case .notice:
            closeVoicePanel(animated: false)
        case .opening:
            break
        }
    }

    /// The words in the field: as said, or through the pill's style first.
    private func voiceDeliver(_ heard: String, utterance: String) {
        let said = VoiceLink.live(heard)
        guard !said.isEmpty, !isSecureField else { closeVoicePanel(); return }
        let style = voiceStyle
        guard let job = style.run, hasFullAccess,
              said.split(whereSeparator: \.isWhitespace).count >= 2 else {
            voiceInsert(said)
            closeVoicePanel()
            return
        }
        voiceRun += 1
        let run = voiceRun
        voiceUtterance = utterance
        showVoicePanel(utterance, .polishing(said))
        Funnel.mark("first_ai")
        log.log("GLYF_VOICE style \(style.rawValue, privacy: .public)")
        // One way in, whichever comes first: the rewrite, a failure (as
        // said, plus one line), ✓ again (as said), or the clock.
        var landed = false
        let land: (String?) -> Void = { [weak self] rewritten in
            guard let self, !landed, run == self.voiceRun else { return }
            landed = true
            self.voicePendingInsert = nil
            self.voiceInsert(rewritten.map { VoiceLink.polished(original: said, cleaned: $0) } ?? said)
            self.closeVoicePanel()
        }
        voicePendingInsert = land
        BackendClient.shared.run(glyfId: job.glyfId, input: said, vars: job.vars, onToken: { _ in },
            onDone: { text, _ in land(text) },
            onError: { [weak self] _ in
                guard let self, !landed, run == self.voiceRun else { return }
                land(nil)
                KeyboardToast.show(in: self.content, text: "Couldn't polish · typed as said")
            })
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, !landed, run == self.voiceRun else { return }
            land(nil)
            KeyboardToast.show(in: self.content, text: "Couldn't polish · typed as said")
        }
    }

    private func voiceInsert(_ words: String) {
        let before = beforeContext ?? ""
        let after = textDocumentProxy.documentContextAfterInput ?? ""
        let text = VoiceLink.fitted(words, before: before, after: after)
        guard !text.isEmpty else { return }
        hostInsert(text)
        log.log("GLYF_VOICE inserted chars=\(text.count)")
        syncAutoShift()
        updateCandidates()
    }

    private func observeVoice() {
        guard !voiceObserving else { return }
        voiceObserving = true
        DarwinBus.shared.observe(VoiceLink.stateNote) { [weak self] in self?.voiceStateChanged() }
    }

    /// On every appearance: an utterance the app is hearing (the one the mic
    /// opened it for) takes the panel; finished words not yet typed go in.
    private func voiceResume() {
        guard hasFullAccess, let s = VoiceLink.readState() else { return }
        // The app couldn't listen (no microphone permission, say): its one
        // line, once, when the person is back — this keyboard may be a new
        // one that never saw the mic tapped.
        if s.phase == .off, let why = s.error, voiceNow - s.heartbeat < 60,
           Self.voiceErrorShown != s.heartbeat {
            Self.voiceErrorShown = s.heartbeat
            log.log("GLYF_VOICE error shown")
            showVoicePanel(nil, .notice(why))
            return
        }
        guard s.phase != .off || s.final != nil || voicePanel != nil else { return }
        observeVoice()
        voiceStateChanged()
    }

    /// A language picked on the voice panel: the in-keyboard recognizer
    /// switches; the app route hears it in the next stretch it starts.
    private func keyboardVoiceLanguageChanged() {
        localVoice?.languageChanged()
        if localVoice == nil { KeyboardVoice.prepare() }
    }

    private func showVoicePanel(_ utterance: String?, _ mode: VoicePanel.Mode) {
        if let utterance { voiceUtterance = utterance }
        voiceNoticeClose?.cancel()
        voiceNoticeClose = nil
        let fresh = voicePanel == nil || voicePanel?.isUp == false
        if fresh {
            voicePanel?.removeFromSuperview()
            let v = VoicePanel()
            v.style = voiceStyle
            v.onCancel = { [weak self] in self?.voiceCancel() }
            v.onDone = { [weak self] in self?.voiceDone() }
            v.onStyle = { s in SettingsStore.update { $0.voiceStyle = s.rawValue } }
            v.onLanguage = { [weak self] id in
                SettingsStore.update { $0.voiceLanguage = id }
                self?.keyboardVoiceLanguageChanged()
            }
            content.addSubview(v)
            voicePanel = v
            v.frame = content.bounds
            v.show(mode)
            v.layoutIfNeeded()
            v.present(alongside: { [weak self] in self?.applySurfaceLayout(animated: false) })
        } else {
            voicePanel?.show(mode)
        }
        switch mode {
        case .notice:
            voicePoll?.invalidate()
            voicePoll = nil
            // One line, read, then the keys come back.
            let work = DispatchWorkItem { [weak self] in
                guard let self, case .notice = self.voicePanel?.mode else { return }
                self.closeVoicePanel()
            }
            voiceNoticeClose = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
        case .polishing:
            voicePoll?.invalidate()
            voicePoll = nil
        default:
            if voicePoll == nil {
                let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.voiceStateChanged() }
                RunLoop.main.add(t, forMode: .common)
                voicePoll = t
            }
        }
    }

    private func closeVoicePanel(animated: Bool = true) {
        voicePoll?.invalidate()
        voicePoll = nil
        voiceNoticeClose?.cancel()
        voiceNoticeClose = nil
        voiceUtterance = nil
        guard let panel = voicePanel else { return }
        voicePanel = nil
        if animated, voiceVisible, panel.isUp {
            // The keys fade back in as the panel goes.
            panel.dismiss(alongside: { [weak self] in self?.applySurfaceLayout(animated: false) })
        } else {
            panel.removeFromSuperview()
            applySurfaceLayout(animated: false)
        }
    }

    private func voiceStateChanged() {
        // Off screen (on the way into Glyf, say): nothing is typed and no
        // line is shown where nobody sees it; the next appearance catches up.
        guard voiceVisible else { return }
        if case .polishing = voicePanel?.mode { return }
        // The keyboard is hearing this one itself: the app's file has no say.
        if localVoiceActive { return }
        let s = VoiceLink.readState()
        let now = voiceNow
        if let d = VoiceLink.deliverable(s, taken: VoiceLink.readTaken(), now: now) {
            VoiceLink.markTaken(d.utterance)
            voiceDeliver(d.text, utterance: d.utterance)
            return
        }
        guard let s else { return }
        switch s.phase {
        case .listening, .finishing:
            guard VoiceLink.alive(s, now: now), let u = s.utterance, u != VoiceLink.readTaken() else { break }
            let words = VoiceLink.live(s.partial)
            showVoicePanel(u, s.phase == .listening ? .listening(words) : .finishing(words))
            voicePanel?.setLevel(s.phase == .listening ? (s.level ?? 0) : 0)
            return
        case .ready, .off:
            break
        }
        guard let panel = voicePanel else { return }
        if case .notice = panel.mode { return }
        // Opening the app takes a moment: the panel waits for it, whatever an
        // old session left in the file, until the app says something new.
        // A fresh app start first resets a dead session's file to off; that
        // is not an answer either.
        if panel.mode == .opening, s.heartbeat < voiceOpenedAt || (s.phase == .off && s.error == nil) {
            // Nothing from the app half a minute on: it never came up.
            if now - voiceOpenedAt > 30 { closeVoicePanel() }
            return
        }
        if case .listening = panel.mode, s.phase == .ready, s.utterance != voiceUtterance,
           VoiceLink.alive(s, now: now) {
            return // the start is on its way to the app
        }
        let why = s.error ?? (s.phase == .off ? "Voice typing stopped"
            : VoiceLink.alive(s, now: now) ? "Didn't catch that" : "Voice typing stopped")
        Self.voiceErrorShown = s.heartbeat
        showVoicePanel(nil, .notice(why))
    }
}

// MARK: - GlyfShellDelegate

extension GlyfKeyboardViewController: GlyfShellDelegate {

    func shellClosed() {
        setSurface(.none)
        keyboardView.rebuild()
        toolbar.reloadItems()
    }

    func shellInsertText(_ text: String) {
        setSurface(.none)
        hostInsert(text)
    }

    func shellInsertShorthand(_ text: String) {
        setSurface(.none)
        let filled = fillShorthand(text)
        hostInsert(filled.text)
        if filled.back > 0 { textDocumentProxy.adjustTextPosition(byCharacterOffset: -filled.back) }
    }

    /// A shorthand's blanks filled where the phone is ({date}, {clipboard}…).
    private func fillShorthand(_ template: String) -> (text: String, back: Int) {
        Smart.fillIn(template, region: SettingsStore.current.region ?? Locale.current.region?.identifier,
                     clipboard: { [weak self] in self?.copiedForShorthand() })
    }

    /// What was copied, for {clipboard}: the keyboard's own copy of it when
    /// it has the latest, or iOS's (which asks "Allow Paste?" for a copy it
    /// hasn't seen: the person asked for it by typing the shorthand).
    private func copiedForShorthand() -> String? {
        guard hasFullAccess else { return nil }
        if !ClipboardStore.pasteboardHasNewContent(), let kept = ClipboardStore.load().first?.text, !kept.isEmpty {
            return kept
        }
        return UIPasteboard.general.string
    }

    func shellInsertTextStaying(_ text: String) {
        hostInsert(text)
        KeyboardToast.show(in: content, text: "Added to the message")
    }

    func shellOpenApp(path: String) {
        openApp(path: path)
    }

    func shellStateChanged() {
        // A setting changed under the menu: appearance and one-handed re-skin
        // the keys, the number row changes the height. All of it lands now,
        // not the next time the keyboard comes up.
        resolveAppearance()
        keyboardView.rebuild()
        keyboardView.refreshBindings()
        if heightConstraint?.constant != totalHeight { applySurfaceLayout(animated: true) }
        toolbar.reloadItems()
        // The strip shows which panel screen is open.
        let header = panelHeader()
        lastPanelTitle = .some(header.1)
        toolbar.showPanelHeader(icon: header.0, title: header.1,
                                canGoBack: shell?.canGoBack == true,
                                keepTools: shellAtMenu)
    }

    func shellOpenSearch() {
        setSurface(.search)
    }

    /// The website's translate: a strip over live keys, not a panel.
    func toggleTranslateHUD() {
        let on = !(SettingsStore.current.translationHUD ?? false)
        SettingsStore.update { $0.translationHUD = on }
        applySurfaceLayout(animated: true)
        if on {
            hud?.refreshTarget()
            notifyHUD()
        }
    }

    func shellOpenTool(_ id: String) {
        openTool(id)
    }

    /// Paying in crypto: the keyboard's pay panel with the wallet on, or the
    /// app's switch for it (Keyboard settings, Money first) with it off.
    private func openCryptoPay() {
        guard GlyfToolbar.walletOn else {
            setSurface(.none)
            openApp(path: "wallet")
            return
        }
        pendingPay = .send(to: nil, amount: nil, token: nil)
        setSurface(.pay)
    }

    /// An option on a partner's panel (Uniswap, Definitive): the trade
    /// panel with that trade on it, or one hop to the app.
    func shellSponsorOption(_ option: SponsorMenu.Option) {
        // The words the panel read as it opened, so a row does what it said.
        switch SponsorMenu.action(for: option, typed: GlyfShell.sponsorTyped, flashChain: SponsorMenu.flashChain) {
        case .trade(let t):
            openTradePanel(t)
        case .openApp(let path):
            setSurface(.none)
            openApp(path: path)
        case .solanaSwap:
            // Buying SOL with what the wallet holds, Jupiter's route.
            let sol = RatesStore.shared.crypto["SOL"].map { String(format: "$%.2f", $0) }
            pendingPay = .buy(mint: PaySurface.wsol, symbol: "SOL", price: sol)
            setSurface(.pay)
        case nil:
            break
        }
    }

    func shellRunGlyf(_ id: String) {
        setSurface(.none)
        // The HUD shows the letter the glyf sits on; one with no key wears the g.
        let letter = SettingsStore.current.bindings.first { $0.value == id }?.key ?? ""
        startSkill(glyfId: id, letter: letter)
    }

    func shellEditNote(id: String?, text: String) {
        pendingEdit = .note(id: id, text: text)
        setSurface(.noteEdit)
    }

    func shellAddDetail(_ kind: DetailKind) {
        pendingEdit = .detail(kind)
        setSurface(.noteEdit)
    }

    func shellAddShorthand() {
        pendingEdit = .shorthand
        setSurface(.noteEdit)
    }

    func shellRunKey(_ letter: String) {
        guard let target = SettingsStore.current.bindings[letter] else { return }
        runBinding(target, letter: letter)
    }

    func shellCopyImage(id: String) {
        guard let data = VaultStore.shared.imageData(id: id),
              let image = UIImage(data: data) else {
            KeyboardToast.show(in: content, text: "That image could not be opened")
            return
        }
        UIPasteboard.general.image = image
        setSurface(.none)
    }

    func shellCopyText(_ text: String) {
        UIPasteboard.general.string = text
        // Our own copy: the strip must not offer it back as a paste.
        ClipboardStore.ignoreNextChange()
    }

    /// Style: the words picked out are replaced by their styled form; with
    /// none, the message so far is.
    func shellApplyStyle(_ id: String) {
        guard let style = Smart.TextStyle(rawValue: id) else { return }
        if let picked = textDocumentProxy.selectedText, !picked.isEmpty {
            hostInsert(Smart.styled(picked, style))
        } else {
            let before = beforeContext ?? ""
            guard !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                KeyboardToast.show(in: content, text: "Type something first")
                return
            }
            for _ in 0..<before.count { hostDelete() }
            hostInsert(Smart.styled(before, style))
        }
        setSurface(.none)
        KeyboardToast.show(in: content, text: style.title)
        updateCandidates()
    }

    func shellOpenLink(_ url: URL) {
        HostAppOpener.open(url, from: self) { _ in }
    }
}

// MARK: - GlyfBarDelegate

extension GlyfKeyboardViewController: GlyfBarDelegate {

    func barClosed() {
        setSurface(.none)
    }

    func barRun(glyfId: String, vars: [String: String], title: String, input: GlyfBar.Input) {
        inlineTarget = nil
        runFromBar(glyfId: glyfId, vars: vars, title: title, input: input)
    }

    func barOpenApp() {
        setSurface(.none)
        openApp(path: "home")
    }

    func barHeightChanged() {
        applySurfaceLayout(animated: true)
    }

    func barPromptActivated(_ editor: InlineEditor) {
        inlineTarget = editor
    }

    func barNeedsRunsRefresh() {
        toolbar.setRunsRemaining(GlyfCatalog.cachedRunsRemaining())
    }
}

// MARK: - TranslatePanelDelegate

extension GlyfKeyboardViewController: TranslatePanelDelegate {

    func translateClosed() {
        inlineTarget = nil
        setSurface(.none)
        syncAutoShift()
        updateCandidates()
    }

    func translateActivated(_ editor: InlineEditor) {
        inlineTarget = editor
        keyboardView.syncAutoShift(wantsCapital: false)
    }

    func translateRequest(_ text: String, target: String,
                          completion: @escaping (BackendClient.Translation?) -> Void) {
        guard hasFullAccess, !isSecureField else { completion(nil); return }
        BackendClient.shared.translate(text: text, target: target, completion: completion)
    }

    func translateWrite(_ text: String, replacing previous: String) -> Bool {
        var before = textDocumentProxy.documentContextBeforeInput ?? ""
        var out = text
        if !previous.isEmpty {
            guard before.hasSuffix(previous) else { return false }
            let keep = before.utf16.count - previous.utf16.count
            // deleteBackward takes a composed character, which in some
            // scripts is less than a Swift Character: delete until only
            // what came before is left.
            var guardCount = 0
            while before.utf16.count > keep, guardCount < 600 {
                hostDelete()
                before = textDocumentProxy.documentContextBeforeInput ?? ""
                guardCount += 1
            }
        } else if !text.isEmpty, let last = before.last, !last.isWhitespace {
            // Never welded onto the word before it.
            out = " " + text
        }
        if !out.isEmpty { hostInsert(out) }
        _ = out
        return true
    }

    func translateLayoutChanged() {
        applySurfaceLayout(animated: true)
    }
}

// MARK: - ShortenPanelDelegate

extension GlyfKeyboardViewController: ShortenPanelDelegate {

    func shortenClosed() {
        inlineTarget = nil
        setSurface(.none)
    }

    func shortenActivated(_ editor: InlineEditor) {
        inlineTarget = editor
        keyboardView.syncAutoShift(wantsCapital: false)
    }

    func shortenDone(_ short: String) {
        inlineTarget = nil
        setSurface(.none)
        hostInsert(Self.spaced(short, after: beforeContext))
        updateCandidates()
    }
}

// MARK: - SearchSurfaceDelegate

extension GlyfKeyboardViewController: SearchSurfaceDelegate {

    func searchActivated(_ editor: InlineEditor) {
        inlineTarget = editor
        keyboardView.syncAutoShift(wantsCapital: false)
    }

    func searchInsert(_ text: String) {
        // Bypass the inline editor — results land in the host field.
        let target = inlineTarget
        inlineTarget = nil
        hostInsert(Self.spaced(text, after: beforeContext))
        inlineTarget = target
        searchHostContext = hostContextKey
    }

    /// A pasted card or contact must not weld itself onto the word before
    /// the caret ("...ooSunset is at" was what a tap gave).
    static func spaced(_ text: String, after before: String?) -> String {
        guard let last = before?.last, !last.isWhitespace, !last.isNewline else { return text }
        return " " + text
    }

    func searchOpenTranslate() {
        setSurface(.translate)
    }

    func searchDeleteBackward() {
        let target = inlineTarget
        inlineTarget = nil
        hostDelete()
        inlineTarget = target
        updateCandidates()
    }

    func searchClosed() {
        inlineTarget = nil
        setSurface(.none)
    }

    func searchLayoutChanged() {
        applySurfaceLayout(animated: true)
    }
}

// MARK: - NoteEditSurfaceDelegate

extension GlyfKeyboardViewController: NoteEditSurfaceDelegate {

    func noteEditActivated(_ editor: InlineEditor) {
        inlineTarget = editor
        // A shortcut or an email starts in lowercase, whatever capital the
        // message field was about to get; a note or a name starts with one.
        keyboardView.syncAutoShift(wantsCapital: noteEdit?.startsWithCapital ?? false)
    }

    /// Saved or not, back to the vault it was opened from, where what was
    /// just added shows.
    func noteEditSaved() {
        inlineTarget = nil
        setSurface(.shell)
        shell?.push("vault")
    }

    func noteEditClosed() {
        inlineTarget = nil
        setSurface(.shell)
        shell?.push("vault")
    }
}

// MARK: - EmojiBoardDelegate

extension GlyfKeyboardViewController: EmojiBoardDelegate {

    func emojiPicked(_ emoji: String) {
        hostInsert(emoji)
    }

    func emojiBackToLetters() {
        setSurface(.none)
    }

    func emojiDeleteBackward() {
        hostDelete()
        syncAutoShift()
        updateCandidates()
    }

    func emojiBoardClosed() {
        inlineTarget = nil
        setSurface(.none)
    }

    func emojiLayoutChanged() {
        applySurfaceLayout(animated: true)
    }

    func emojiSearchDismissed() {
        inlineTarget = nil
    }

    func emojiSearchActivated(_ editor: InlineEditor) {
        inlineTarget = editor
        // Apple's emoji search starts in lowercase, whatever capital the
        // message field was about to get.
        keyboardView.syncAutoShift(wantsCapital: false)
    }

    var emojiBoardHasFullAccess: Bool { hasFullAccess }

    func emojiBoardType(_ text: String) {
        // ":-)" is a word of its own: glued to the one before it reads as
        // "later:-)". Emoji need no space; emoticons do.
        hostInsert(Self.spaced(text, after: beforeContext))
        syncAutoShift()
        updateCandidates()
    }

    /// No keyboard can type a picture into another app, so a GIF or sticker
    /// goes on the pasteboard and the person pastes it, which is how Gboard
    /// for iPhone does it. The board stays up for the next one.
    func emojiBoardSend(_ item: MediaItem, kind: MediaKind, done: @escaping (Bool) -> Void) {
        let noun = kind == .gifs ? "GIF" : "Sticker"
        guard hasFullAccess else {
            KeyboardToast.show(in: content, text: "Turn on Full Access to send a \(noun.lowercased())")
            done(false)
            return
        }
        MediaClient.shared.fullData(item.url) { [weak self] data in
            guard let self else { return }
            guard let data, MediaClient.copyToPasteboard(data) else {
                KeyboardToast.show(in: self.content, text: "That \(noun.lowercased()) didn't download. Try again")
                done(false)
                return
            }
            ClipboardStore.ignoreNextChange()
            MediaRecents.push(item, kind: kind)
            done(true)
        }
    }
}

// MARK: - TranslationHUDDelegate (§6.13 T)

extension GlyfKeyboardViewController: TranslationHUDDelegate {

    func hudRequestTranslation(of text: String, target: String?,
                               completion: @escaping (BackendClient.Translation?) -> Void) {
        guard hasFullAccess, !isSecureField else { completion(nil); return }
        BackendClient.shared.translate(text: text, target: target, completion: completion)
    }

    func hudReplaceDraft(with text: String, replacing span: String) {
        // Only what was translated goes, and only if it is still what ends
        // the text: typing since then, or a longer draft, stays untouched.
        guard !span.isEmpty, (beforeContext ?? "").hasSuffix(span) else {
            KeyboardToast.show(in: content, text: "The text changed since the translation")
            return
        }
        for _ in 0..<span.count { hostDelete() }
        hostInsert(text)
        syncAutoShift()
        updateCandidates()
    }

    func hudClosed() {
        SettingsStore.update { $0.translationHUD = false }
        applySurfaceLayout(animated: true)
    }
}

// MARK: - TonesPopupDelegate (§6.13 R)

extension GlyfKeyboardViewController: TonesPopupDelegate {

    func tonesPicked(_ tone: String) {
        dismissTonesPopup()
        openBar(autoRun: "rewrite.tone", vars: ["tone": tone])
    }

    func tonesClosed() {
        dismissTonesPopup()
    }
}

// MARK: - ConnectorSurfaceDelegate (§6.12 C)

extension GlyfKeyboardViewController: ConnectorSurfaceDelegate {

    func connectorInsert(_ text: String) {
        setSurface(.none)
        hostInsert(Self.spaced(text, after: beforeContext))
        syncAutoShift()
        updateCandidates()
    }

    func connectorClosed() {
        setSurface(.none)
    }

    func connectorToast(_ text: String) {
        KeyboardToast.show(in: content, text: text)
    }

    func connectorSearchActivated(_ editor: InlineEditor) {
        inlineTarget = editor
    }

    func connectorLayoutChanged() {
        applySurfaceLayout(animated: true)
    }

    func connectorSearchDismissed() {
        inlineTarget = nil
    }

    func connectorOpenApp(path: String) {
        openApp(path: path)
    }
}

// MARK: - TradeSurfaceDelegate

extension GlyfKeyboardViewController: TradeSurfaceDelegate {

    /// Signing is the person's own wallet app's (SPEC §1.5: the keyboard
    /// never holds a key and never signs): one hop to Glyf, which asks
    /// MetaMask or Phantom, and the outcome comes back as a toast.
    func tradeHandOff(query: [String: String]) {
        setSurface(.none)
        if let pay = TradeIntent.phantomSend(query) {
            openApp(path: "pay", query: pay)
            return
        }
        openApp(path: "trade", query: query)
    }

    /// No wallet connected for this chain yet: Profile › Wallet in the app.
    func tradeSetUpWallet() {
        setSurface(.none)
        openApp(path: "wallet")
    }

    func tradeToast(_ text: String) {
        KeyboardToast.show(in: content, text: text)
    }

    /// A value or a token search opened or closed on the trade panel: the
    /// keys come up on the digits (or letters) and leave again after.
    func tradeLayoutChanged() {
        guard surface == .trade else { return }
        inlineTarget?.isActive = false
        let editor = trade?.activeEditor
        inlineTarget = editor
        editor?.isActive = true
        keyboardView.context = fieldContext
        keyboardView.setMode(.letters)
        if editor != nil, trade?.wantsDecimalPad != true { keyboardView.syncAutoShift(wantsCapital: false) }
        applySurfaceLayout(animated: true)
    }

    /// The trade panel with `intent` on it, as if it had been typed: the g
    /// menu's sponsor rows, the strip's trade chip and any prefilled entry.
    func openTradePanel(_ intent: TradeIntent) {
        pendingTrade = intent
        setSurface(.trade)
    }
}

// MARK: - PotSurfaceDelegate

extension GlyfKeyboardViewController: PotSurfaceDelegate {

    /// The pot's line or the proposal's, in the chat as is; the panel goes.
    func potInsert(_ text: String) {
        setSurface(.none)
        hostInsert(Self.spaced(text, after: beforeContext))
        syncAutoShift()
        updateCandidates()
    }

    /// Trezu, where members vote and file payouts with their own NEAR wallet.
    func potOpen(_ url: String) {
        guard let u = URL(string: url), u.scheme == "https" else { return }
        HostAppOpener.open(u, from: self) { _ in }
    }

    /// The payee's account being typed: the letters come up under its strip.
    func potLayoutChanged() {
        guard surface == .pot else { return }
        inlineTarget?.isActive = false
        let editor = pot?.activeEditor
        inlineTarget = editor
        editor?.isActive = true
        keyboardView.context = fieldContext
        keyboardView.setMode(.letters)
        if editor != nil { keyboardView.syncAutoShift(wantsCapital: false) }
        applySurfaceLayout(animated: true)
    }

    /// The pot a chip means (the typed DAO, the saved pot, the word's), or
    /// "Add your pot in Glyf" on the strip when there is none.
    func openPot(_ ask: PotAsk) {
        let s = SettingsStore.current
        guard let dao = ask.daoAccount(saved: s.nearPot, account: s.nearAccount) else {
            toolbar.showSmart(.action(label: PotAsk.noPot, query: "", intent: "note"))
            return
        }
        pendingPot = (ask, dao)
        setSurface(.pot)
    }

    /// The Request button (docs/NEAR-SPEC.md): POST /near/requests with
    /// where this person is paid, then the answer's words at the cursor,
    /// no toast. No wallet to be paid in: the strip says so and nothing is
    /// posted; a refusal is said on the strip in the server's words.
    func requestPayLink(_ ask: PayAsk) {
        let s = SettingsStore.current
        guard let r = PayAsk.receiver(chain: ask.chain, evm: s.evmAddress, solana: s.walletAddress, near: s.nearAccount) else {
            toolbar.showSmart(.action(label: PayAsk.noWallet, query: "", intent: "note"))
            return
        }
        toolbar.showSmart(.action(label: "Making the pay link…", query: "", intent: "note"))
        _ = BackendClient.shared.evmJSONResult(path: "/near/requests", body: ask.body(to: r.to, chain: r.chain)) {
            [weak self] ok, obj in
            guard let self else { return }
            if ok, let text = obj?["text"] as? String, !text.isEmpty {
                self.suggestedChip = nil
                self.suggestedFor = ""
                self.toolbar.showSmart(nil)
                self.hostInsert(Self.spaced(text, after: self.beforeContext))
                self.syncAutoShift()
                self.updateCandidates()
            } else {
                let words = (obj?["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Couldn't make the link. Try again"
                self.toolbar.showSmart(.action(label: words, query: "", intent: "note"))
            }
        }
    }
}

// MARK: - PaySurfaceDelegate

extension GlyfKeyboardViewController: MarketSurfaceDelegate {

    func marketBuy(mint: String, symbol: String, price: String?) {
        guard GlyfToolbar.walletOn else { setSurface(.none); openApp(path: "wallet"); return }
        // A share Base has ($apple): bought there with USDC, on Uniswap.
        if let ticker = TradeIntent.baseStock(symbol), let t = TradeIntent.parse("buy $10 of \(ticker.lowercased()) on base") {
            openTradePanel(t)
            return
        }
        pendingPay = .buy(mint: mint, symbol: symbol, price: price)
        setSurface(.pay)
    }

    /// The chart's More crypto tools: the Crypto app back on, and open.
    func marketMoreCrypto() {
        SettingsStore.update { $0.cryptoApp = true }
        openTool("crypto")
    }

    func marketSell(mint: String, symbol: String) {
        guard GlyfToolbar.walletOn else { setSurface(.none); openApp(path: "wallet"); return }
        // Selling is a buy of USDC paid in the token.
        pendingPay = .buy(mint: PaySurface.usdcMint, symbol: "USDC", price: nil)
        pendingPayWith = (mint, symbol)
        setSurface(.pay)
    }
}

extension GlyfKeyboardViewController: PaySurfaceDelegate {

    /// The panel and its amount strip trade places: the keys come up on
    /// the digits while the amount is typed, and leave again after.
    func payLayoutChanged() {
        guard surface == .pay else { return }
        let editor = pay?.activeEditor
        inlineTarget = editor
        pay?.amountEditor.isActive = editor != nil
        // An amount gets Apple's decimal pad, digits only (Arpit,
        // 2026-10-06: "the amount enter should open numpad"), not the
        // number-and-symbol layer.
        keyboardView.context = fieldContext
        keyboardView.setMode(.letters)
        applySurfaceLayout(animated: true)
    }

    /// The keys the field asks for, or the decimal pad while an amount is
    /// typed into the pay panel.
    private var fieldContext: KeyboardContext {
        if surface == .pay, pay?.activeEditor != nil { return .decimalPad }
        if surface == .upi, upi?.activeEditor != nil {
            return upi?.wantsDecimalPad == true ? .decimalPad : KeyboardContext(keyboardType: upi?.editing == .id ? .emailAddress : .default)
        }
        if surface == .trade, trade?.wantsDecimalPad == true { return .decimalPad }
        if surface == .trade, trade?.activeEditor != nil { return KeyboardContext(keyboardType: .default) }
        if surface == .pot, pot?.activeEditor != nil { return KeyboardContext(keyboardType: .default) }
        if surface == .noteEdit, let keys = noteEdit?.keysContext { return keys }
        return KeyboardContext(keyboardType: textDocumentProxy.keyboardType)
    }

    /// The one hop iOS forces: the app opens, builds the payment and opens
    /// Phantom at once; the keyboard is back on the keys for the return.
    func payHandOff(query: [String: String]) {
        setSurface(.none)
        openApp(path: "pay", query: query)
    }

    func payConnect() {
        setSurface(.none)
        openApp(path: "wallet")
    }

    func payToast(_ text: String) {
        KeyboardToast.show(in: content, text: text)
    }
}


// MARK: - UpiPaySurfaceDelegate

extension GlyfKeyboardViewController: UpiPaySurfaceDelegate {

    func upiLayoutChanged() {
        guard surface == .upi else { return }
        inlineTarget?.isActive = false
        let editor = upi?.activeEditor
        inlineTarget = editor
        editor?.isActive = true
        keyboardView.context = fieldContext
        keyboardView.setMode(.letters)
        if editor != nil { keyboardView.syncAutoShift(wantsCapital: false) }
        applySurfaceLayout(animated: true)
    }

    func upiSwitchToCrypto() {
        openCryptoPay()
    }

    /// The person's UPI app with the payment on it; an app that won't take
    /// the link opens plain, the ID already copied.
    func upiOpen(_ urls: [URL], completion: @escaping (Bool) -> Void) {
        guard let url = urls.first else { completion(false); return }
        HostAppOpener.openReporting(url, from: self) { [weak self] opened in
            guard let self else { return }
            if opened || urls.count == 1 { completion(opened); return }
            // GPay's older tez:// when gpay:// opened nothing.
            self.upiOpen(Array(urls.dropFirst()), completion: completion)
        }
    }
}

// MARK: - Pay a copied UPI ID / QR

extension GlyfKeyboardViewController {

    /// The strip's Pay chip for a copied payment: a UPI ID or upi:// link in
    /// the copy, or a freshly copied picture (a QR to read on tap; reading it
    /// is what asks iOS for the paste). nil leaves the strip as it was.
    /// Swaps the link the message ends on for its tinyurl.com one; from the
    /// menu, with no link there, a copied link goes in short. TinyURL needs
    /// the network, so Full Access.
    func shortenLink(fromMenu: Bool) {
        guard hasFullAccess else {
            KeyboardToast.show(in: content, text: "Turn on Full Access to shorten links")
            return
        }
        let proxy = textDocumentProxy
        if let found = LinkShortener.linkToShorten(before: proxy.documentContextBeforeInput ?? "") {
            LinkShortener.shorten(found.link) { [weak self] short in
                guard let self else { return }
                guard let short else {
                    KeyboardToast.show(in: self.content, text: "Couldn't shorten that link")
                    return
                }
                // Only while the message still ends on that link.
                let tail = found.link + found.trailing
                guard (proxy.documentContextBeforeInput ?? "").hasSuffix(tail) else { return }
                for _ in 0..<tail.count { proxy.deleteBackward() }
                proxy.insertText(short + found.trailing)
            }
            return
        }
        guard fromMenu else {
            KeyboardToast.show(in: content, text: "No link to shorten")
            return
        }
        // No link in the message: the Shorten link box (Arpit, 16 Dec: "open
        // me a link shortener with a text box"), holding the keyboard's own
        // latest copy when it is a link. Reading iOS's pasteboard raises
        // "Allow Paste?", so anything else comes in through its Paste button.
        let fresh = !ClipboardStore.pasteboardHasNewContent()
        if fresh, let kept = ClipboardStore.load().first?.text, let copied = LinkShortener.copiedLink(kept) {
            pendingShortenLink = copied
        }
        setSurface(.shorten)
    }

    private func shortenCopied(_ copied: String) {
        let proxy = textDocumentProxy
        LinkShortener.shorten(copied) { [weak self] short in
            guard let self else { return }
            guard let short else {
                KeyboardToast.show(in: self.content, text: "Couldn't shorten that link")
                return
            }
            let before = proxy.documentContextBeforeInput ?? ""
            proxy.insertText((before.last.map { $0.isWhitespace } ?? true ? "" : " ") + short)
        }
    }

    static func isShareChip(_ chip: Smart.Chip) -> Bool {
        if case .action(_, _, "shareglyf") = chip { return true }
        return false
    }

    func upiChip(current: Smart.Chip?, paste: String?, tailEmpty: Bool) -> Smart.Chip? {
        guard UpiPaySurface.available, Entitlements.allows("pay"), hasFullAccess else { return nil }
        if fieldHint(emptyField: tailEmpty).kind == "email" { return nil }
        switch current {
        case nil, .paste?: break
        default: return nil
        }
        if let p = paste, let pay = UpiLink.parse(p) {
            return .action(label: UpiLink.chipLabel(pay), query: p, intent: "upi")
        }
        if current == nil, tailEmpty, UIPasteboard.general.hasImages, !UIPasteboard.general.hasStrings,
           ClipboardStore.pasteboardHasNewContent() {
            return .action(label: "Pay from copied QR", query: "", intent: "upiqr")
        }
        return nil
    }

    /// The chip's tap: the UPI form, filled from the copy. A picture is read
    /// here (Core Image, on the phone).
    func payCopiedUpi(query: String, fromQR: Bool) {
        var pay: UpiLink.Payment?
        if fromQR {
            if let image = UIPasteboard.general.image, let ci = image.ciImage ?? image.cgImage.map(CIImage.init(cgImage:)) {
                pay = UpiLink.qrPayment(in: ci)
            }
            ClipboardStore.ignoreNextChange()
            guard pay != nil else {
                KeyboardToast.show(in: content, text: "No UPI QR in that picture")
                return
            }
        } else {
            pay = UpiLink.parse(query)
        }
        pendingUpi = pay
        openTool("pay")
    }
}

// MARK: - QA screenshots of the typed tools

/// With `debug-shots` in the App Group folder (a QA run puts it there), the
/// keyboard opens Search, Translate, Ask Glyf and Shorten link in turn and
/// saves a picture of each to `shots/`, then deletes the flag. Without the
/// flag it does nothing.
extension GlyfKeyboardViewController {
    private func runDebugShotsIfAsked() {
        guard let base = AppGroupStore.containerURL?.appendingPathComponent("bridge") else { return }
        let flag = base.appendingPathComponent("debug-shots")
        guard FileManager.default.fileExists(atPath: flag.path) else { return }
        try? FileManager.default.removeItem(at: flag)
        let out = base.appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        typealias C = BackendClient.SearchCard
        func q(_ t: String, recent: Bool) -> C {
            var c = C(kind: "query", id: t, title: t, url: "")
            c.source = recent ? "recent" : "trending"
            return c
        }
        func video(_ t: String, _ ch: String, _ d: String) -> C {
            var c = C(kind: "video", id: t, title: t, url: "https://youtube.com")
            c.channel = ch; c.duration = d; c.domain = "youtube.com"
            return c
        }
        func place(_ t: String, _ a: String, _ r: Double) -> C {
            var c = C(kind: "place", id: t, title: t, url: "https://maps.google.com")
            c.address = a; c.rating = r; c.ratingCount = 1200; c.openNow = true; c.distance = "0.4 km"
            return c
        }
        let rows = [q("what time does the sun set", recent: true), q("what is computer", recent: true),
                    q("Restaurants near me", recent: false)]
        let steps: [(String, () -> Void)] = [
            ("01-search", { self.setSurface(.search); self.search?.debugShow(.web, rows: rows) }),
            ("02-search-typing", { self.search?.debugShow(.web, rows: Array(rows.prefix(2)), query: "weather tom") }),
            ("03-youtube", { self.search?.debugShow(.youtube, browse: [
                video("Lo-fi beats to study to", "Lofi Girl", "LIVE"),
                video("Dune: Part Three | Official Trailer", "Warner Bros.", "2:31"),
                video("How the iPhone keyboard works", "Marques Brownlee", "12:04")]) }),
            ("04-maps", { self.search?.debugShow(.maps, browse: [
                place("Blue Tokai Coffee", "Hauz Khas Village", 4.5),
                place("Lodhi Garden", "Lodhi Road", 4.7)]) }),
            ("05-translate", { self.setSurface(.translate) }),
            ("06-translate-typed", { self.translatePanel?.editor.setText("see you tomorrow") }),
            ("07-translate-list", { self.translatePanel?.debugPick(.to) }),
            ("08-ask", { self.setSurface(.none); self.openBar(autoRun: nil) }),
            ("09-shorten", { self.setSurface(.shorten) }),
            ("10-shorten-typed", { self.shortenPanel?.editor.setText("https://www.example.com/a/very/long/link?ref=newsletter") }),
            ("11-done", { self.setSurface(.none) }),
        ]
        func run(_ i: Int) {
            guard i < steps.count else { return }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self else { return }
                let size = self.view.bounds.size
                let image = UIGraphicsImageRenderer(size: size).image { _ in
                    self.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                }
                try? image.pngData()?.write(to: out.appendingPathComponent("\(steps[i].0).png"))
                run(i + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { run(0) }
    }
}
