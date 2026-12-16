import UIKit

protocol GlyfBarDelegate: AnyObject {
    func barClosed()
    /// Runs a glyf on the bar's input: the prompt typed here, or one of the
    /// person's own glyfs. The answer plays out in the act panel.
    func barRun(glyfId: String, vars: [String: String], title: String, input: GlyfBar.Input)
    func barPromptActivated(_ editor: InlineEditor)
    /// No Full Access: the app is where it gets turned on.
    func barOpenApp()
    func barHeightChanged()
    func barNeedsRunsRefresh()
}

/// §6.4 Ask Glyf. Holding glyf with nothing typed (or Ask in the g menu)
/// turns the strip into one prompt: close where the g was, "Ask Glyf" and its
/// send arrow across the rest, the keys live underneath and typing into it.
/// A second row shows only when there is something for it: the copied text
/// the prompt will work on (tap it to leave it out) and the person's own
/// glyfs. Answers open in the act panel, like everything else AI.
final class GlyfBar: UIView {

    weak var delegate: GlyfBarDelegate?

    struct Input {
        var text: String
        var source: String        // "field" | "clipboard" | "empty"
        var consumedBefore: Int   // chars of before-context an answer replaces
        /// The after-cursor text the run also read, replaced with it.
        var after = ""
    }

    private(set) var input = Input(text: "", source: "empty", consumedBefore: 0)
    private var hasFullAccess = false

    static let chipsRowHeight: CGFloat = 46
    static let fieldRowHeight: CGFloat = 48
    /// Gboard's card (Arpit, 16 Dec): quick asks over the box, ← in the box.
    static var cardHeight: CGFloat { 8 + chipsRowHeight + fieldRowHeight + 8 }
    /// What the bar adds beyond the strip's own height. The same whatever
    /// the chips, so the keys never move under the finger.
    var extraHeight: CGFloat { max(0, GlyfBar.cardHeight - Glass.toolbarHeight) }

    private let card = UIView()
    private let line = UIView()

    private let closeButton = UIButton(type: .system)
    private let promptEditor = InlineEditor(placeholder: "Ask Glyf anything", symbol: "sparkles")
    private let runButton = UIButton(type: .system)
    private let accessButton = UIButton(type: .system)
    private let chipsScroll = ControlScrollView()
    private let chipsStack = UIStackView()

    init() {
        super.init(frame: .zero)
        backgroundColor = Glass.touchableGrid
        card.backgroundColor = Glass.surfaceCard
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        addSubview(card)
        line.backgroundColor = Glass.strokeHairline
        card.addSubview(line)

        // ← in the box closes, as in Search and Translate.
        closeButton.setImage(UIImage(systemName: "arrow.left"), for: .normal)
        closeButton.setPreferredSymbolConfiguration(
            UIImage.SymbolConfiguration(pointSize: 17, weight: .medium), forImageIn: .normal)
        closeButton.tintColor = Glass.textPrimary
        closeButton.accessibilityIdentifier = "bar:close"
        closeButton.accessibilityLabel = "Close"
        closeButton.addAction(UIAction { [weak self] _ in self?.delegate?.barClosed() },
                              for: .touchUpInside)
        card.addSubview(closeButton)

        promptEditor.useFlatStyle()
        promptEditor.showsEnd = true
        promptEditor.accessibilityIdentifier = "bar:prompt"
        promptEditor.onChange = { [weak self] _ in self?.updateRun() }
        promptEditor.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(promptTapped)))
        card.addSubview(promptEditor)

        runButton.setImage(UIImage(systemName: "arrow.up"), for: .normal)
        runButton.setPreferredSymbolConfiguration(
            UIImage.SymbolConfiguration(pointSize: 12, weight: .bold), forImageIn: .normal)
        runButton.accessibilityIdentifier = "bar:run"
        runButton.accessibilityLabel = "Ask"
        runButton.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        card.addSubview(runButton)

        accessButton.setImage(UIImage(systemName: "lock.fill"), for: .normal)
        accessButton.setPreferredSymbolConfiguration(
            UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold), forImageIn: .normal)
        accessButton.setTitle("  Allow Full Access to ask Glyf", for: .normal)
        accessButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        accessButton.titleLabel?.lineBreakMode = .byTruncatingTail
        accessButton.setTitleColor(Glass.textPrimary, for: .normal)
        accessButton.tintColor = Glass.accentPrimary
        accessButton.backgroundColor = .clear
        accessButton.contentHorizontalAlignment = .leading
        accessButton.accessibilityIdentifier = "bar:access"
        accessButton.addAction(UIAction { [weak self] _ in self?.delegate?.barOpenApp() },
                               for: .touchUpInside)
        card.addSubview(accessButton)

        chipsScroll.showsHorizontalScrollIndicator = false
        card.addSubview(chipsScroll)
        chipsStack.axis = .horizontal
        chipsStack.spacing = 6
        chipsStack.alignment = .center
        chipsScroll.addSubview(chipsStack)
        updateRun()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Lifecycle

    /// Called by the VC when the bar opens.
    func present(input: Input, hasFullAccess: Bool) {
        self.input = input
        self.hasFullAccess = hasFullAccess
        promptEditor.clear()
        promptEditor.isHidden = !hasFullAccess
        runButton.isHidden = !hasFullAccess
        accessButton.isHidden = hasFullAccess
        rebuildChips()
        updateRun()
        // Holding glyf to ask means typing the ask next: the keys go here.
        if hasFullAccess { promptTapped() }
        delegate?.barNeedsRunsRefresh()
        setNeedsLayout()
    }

    @objc private func promptTapped() {
        promptEditor.isActive = true
        delegate?.barPromptActivated(promptEditor)
    }

    func deactivatePrompt() { promptEditor.isActive = false }

    /// Send arrow and return both ask.
    func submit() {
        let p = promptEditor.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasFullAccess, !p.isEmpty else { return }
        delegate?.barRun(glyfId: "custom.prompt", vars: ["prompt": p], title: p, input: input)
    }

    private func updateRun() {
        let ready = !promptEditor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        runButton.backgroundColor = ready ? Glass.textPrimary : Glass.fillField
        runButton.tintColor = ready ? (Glass.isDark ? Glass.brandInk : .white) : Glass.textSecondary
    }

    // MARK: Chips

    private func rebuildChips() {
        chipsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard hasFullAccess else { return }
        let text = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.source != "empty", !text.isEmpty {
            let copied = input.source == "clipboard"
            let chip = ContextChip(symbol: copied ? "doc.on.clipboard" : "text.cursor",
                                   text: "“\(GlyfBar.preview(text))”")
            chip.accessibilityIdentifier = "bar:context"
            chip.accessibilityLabel = copied ? "Copied text, tap to leave it out"
                                             : "Your text, tap to leave it out"
            chip.addAction(UIAction { [weak self] _ in self?.dropContext() }, for: .touchUpInside)
            chipsStack.addArrangedSubview(chip)
        }
        // Quick asks: on the text when there is some, else a start.
        for ask in GlyfBar.quickAsks(hasText: input.source != "empty" && !text.isEmpty) {
            let b = chipButton(ask)
            b.accessibilityIdentifier = "bar:ask:\(ask)"
            b.addAction(UIAction { [weak self] _ in self?.runQuick(ask) }, for: .touchUpInside)
            chipsStack.addArrangedSubview(b)
        }
        // The person's own glyfs, one tap each.
        let mine = (SettingsStore.current.customTitles ?? [:])
            .sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
        for (glyfId, title) in mine {
            let b = chipButton(title)
            b.accessibilityIdentifier = "chip:\(glyfId)"
            b.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.delegate?.barRun(glyfId: glyfId, vars: [:], title: title, input: self.input)
            }, for: .touchUpInside)
            chipsStack.addArrangedSubview(b)
        }
        setNeedsLayout()
    }

    /// A chip in the card's top row.
    private func chipButton(_ title: String) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        b.setTitleColor(Glass.textPrimary, for: .normal)
        b.backgroundColor = Glass.fillField
        b.layer.cornerRadius = 16
        b.layer.cornerCurve = .continuous
        b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 13, bottom: 0, right: 13)
        b.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return b
    }

    /// Asks one tap away, so the box is never a blank page.
    static func quickAsks(hasText: Bool) -> [String] {
        hasText
            ? ["Reply to this", "Fix grammar", "Make it shorter", "More friendly", "More formal", "Summarize"]
            : ["Write a birthday wish", "Say sorry nicely", "Invite friends to dinner", "Ask for a day off"]
    }

    private func runQuick(_ ask: String) {
        guard hasFullAccess else { return }
        delegate?.barRun(glyfId: "custom.prompt", vars: ["prompt": ask], title: ask, input: input)
    }

    /// Leave the copied text out: the prompt runs on its own.
    private func dropContext() {
        input = Input(text: "", source: "empty", consumedBefore: 0)
        rebuildChips()
    }

    /// One line of the context, short enough for its chip.
    static func preview(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > 30 ? String(flat.prefix(30)) + "…" : flat
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let ch = GlyfBar.chipsRowHeight, fh = GlyfBar.fieldRowHeight
        card.frame = CGRect(x: 10, y: 8, width: w - 20, height: ch + fh)
        let cw = card.bounds.width
        let px = 1 / UIScreen.main.scale
        line.frame = CGRect(x: 0, y: ch - px, width: cw, height: px)
        chipsScroll.frame = CGRect(x: 0, y: 0, width: cw, height: ch)
        let fit = chipsStack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        chipsStack.frame = CGRect(x: 8, y: (ch - 32) / 2, width: fit.width, height: 32)
        chipsScroll.contentSize = CGSize(width: fit.width + 16, height: ch)

        closeButton.frame = CGRect(x: 4, y: ch, width: 44, height: fh)
        let runD: CGFloat = 32
        runButton.frame = CGRect(x: cw - runD - 8, y: ch + (fh - runD) / 2, width: runD, height: runD)
        runButton.layer.cornerRadius = runD / 2
        promptEditor.frame = CGRect(x: 44, y: ch + 4, width: runButton.frame.minX - 44 - 4, height: fh - 8)
        promptEditor.trailingInset = 4
        accessButton.frame = CGRect(x: 44, y: ch, width: cw - 52, height: fh)
    }
}

/// The text a prompt will work on, quoted, with a cross to leave it out.
private final class ContextChip: UIControl {
    private let icon = UIImageView()
    private let label = UILabel()
    private let cross = UIImageView()

    init(symbol: String, text: String) {
        super.init(frame: .zero)
        backgroundColor = Glass.surfaceCard
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        icon.image = UIImage(systemName: symbol)
        icon.preferredSymbolConfiguration = .init(pointSize: 11, weight: .semibold)
        icon.tintColor = Glass.accentPrimary
        icon.contentMode = .center
        addSubview(icon)
        label.text = text
        label.font = .systemFont(ofSize: 13)
        label.textColor = Glass.textPrimary
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        cross.image = UIImage(systemName: "xmark")
        cross.preferredSymbolConfiguration = .init(pointSize: 9, weight: .bold)
        cross.tintColor = Glass.textSecondary
        cross.contentMode = .center
        addSubview(cross)
        for v in [icon, label, cross] { v.isUserInteractionEnabled = false }
        heightAnchor.constraint(equalToConstant: 32).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private var labelWidth: CGFloat { min(label.intrinsicContentSize.width, 200) }

    override var intrinsicContentSize: CGSize {
        CGSize(width: 11 + 16 + 6 + labelWidth + 8 + 12 + 11, height: 32)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        icon.frame = CGRect(x: 11, y: 0, width: 16, height: h)
        label.frame = CGRect(x: 33, y: 0, width: labelWidth, height: h)
        cross.frame = CGRect(x: bounds.width - 11 - 12, y: 0, width: 12, height: h)
    }
}
