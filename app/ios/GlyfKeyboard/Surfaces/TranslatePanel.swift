import UIKit

protocol TranslatePanelDelegate: AnyObject {
    func translateClosed()
    func translateActivated(_ editor: InlineEditor)
    func translateRequest(_ text: String, target: String,
                          completion: @escaping (BackendClient.Translation?) -> Void)
    /// Puts `text` in the message where `previous` (what the panel last
    /// wrote) ends it. False when the message no longer ends with it.
    func translateWrite(_ text: String, replacing previous: String) -> Bool
    func translateLayoutChanged()
}

/// Translate the way Gboard does it (Arpit, 16 Dec: "very unintuitive which
/// language to which language. Why do I have to tap again and again?"):
/// From ⇄ To across the top, each a tap away from a list of languages, a box
/// the keys type into, and the translation written into the message as you
/// type. Closing leaves the translation there.
final class TranslatePanel: UIView, UITableViewDataSource, UITableViewDelegate {

    weak var delegate: TranslatePanelDelegate?

    /// Gboard's card: the languages over the box, 8pt clear above and below.
    static let langRowHeight: CGFloat = 46
    static let boxRowHeight: CGFloat = 48
    /// What the panel takes over the keys while typing.
    static var stripHeight: CGFloat { 8 + langRowHeight + boxRowHeight + 8 }

    /// Picking a language fills the keyboard; typing keeps the keys.
    private(set) var picking: Side?
    enum Side { case from, to }

    /// nil = detect the language.
    private(set) var from: String?
    private(set) var to: String
    private var detected: String?

    let editor = InlineEditor(placeholder: "Type or paste text")
    private let card = UIView()
    private let line = UIView()
    private let closeButton = UIButton(type: .system)
    private let fromButton = UIButton(type: .system)
    private let toButton = UIButton(type: .system)
    private let swapButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let pickHeader = ToolHeader(title: "Translate from", image: nil, back: true, id: "translate:pick")
    private let table = UITableView(frame: .zero, style: .plain)

    /// What the panel last put in the message.
    private(set) var written = ""
    private var pending: DispatchWorkItem?
    private var asked = ""

    init() {
        let s = SettingsStore.current
        from = s.translateFrom
        to = s.translateTo ?? BackendClient.translatePair.secondary
        super.init(frame: .zero)
        backgroundColor = Glass.touchableGrid
        accessibilityIdentifier = "translate:panel"

        card.backgroundColor = Glass.surfaceCard
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        addSubview(card)
        line.backgroundColor = Glass.strokeHairline
        card.addSubview(line)

        // ← in the box closes, as on Gboard; the translation stays.
        closeButton.setImage(UIImage(systemName: "arrow.left"), for: .normal)
        closeButton.setPreferredSymbolConfiguration(.init(pointSize: 17, weight: .medium), forImageIn: .normal)
        closeButton.tintColor = Glass.textPrimary
        closeButton.accessibilityIdentifier = "translate:close"
        closeButton.accessibilityLabel = "Close translate"
        closeButton.addAction(UIAction { [weak self] _ in self?.delegate?.translateClosed() }, for: .touchUpInside)
        card.addSubview(closeButton)

        for (b, side) in [(fromButton, Side.from), (toButton, Side.to)] {
            var cfg = UIButton.Configuration.plain()
            cfg.image = UIImage(systemName: "chevron.down")?
                .applyingSymbolConfiguration(.init(pointSize: 10, weight: .bold))
            cfg.imagePlacement = .trailing
            cfg.imagePadding = 5
            cfg.titleLineBreakMode = .byTruncatingTail
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
            cfg.baseForegroundColor = Glass.textPrimary
            b.configuration = cfg
            b.accessibilityIdentifier = side == .from ? "translate:from" : "translate:to"
            b.addAction(UIAction { [weak self] _ in self?.startPicking(side) }, for: .touchUpInside)
            card.addSubview(b)
        }

        swapButton.setImage(UIImage(systemName: "arrow.left.arrow.right"), for: .normal)
        swapButton.setPreferredSymbolConfiguration(.init(pointSize: 16, weight: .semibold), forImageIn: .normal)
        swapButton.tintColor = Glass.accentPrimary
        swapButton.accessibilityIdentifier = "translate:swap"
        swapButton.accessibilityLabel = "Swap languages"
        swapButton.addAction(UIAction { [weak self] _ in self?.swap() }, for: .touchUpInside)
        card.addSubview(swapButton)

        editor.accessibilityIdentifier = "translate:box"
        editor.showsEnd = true
        editor.useFlatStyle()
        editor.setLeading(nil)
        editor.onChange = { [weak self] t in self?.textChanged(t) }
        editor.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(activate)))
        card.addSubview(editor)
        spinner.hidesWhenStopped = true
        spinner.color = Glass.textSecondary
        card.addSubview(spinner)

        pickHeader.closeButton.addAction(UIAction { [weak self] _ in self?.stopPicking() }, for: .touchUpInside)
        pickHeader.isHidden = true
        addSubview(pickHeader)

        table.backgroundColor = Glass.touchableGrid
        table.separatorStyle = .none
        table.dataSource = self
        table.delegate = self
        table.showsVerticalScrollIndicator = true
        table.sectionHeaderTopPadding = 0
        table.register(UITableViewCell.self, forCellReuseIdentifier: "lang")
        table.accessibilityIdentifier = "translate:list"
        table.isHidden = true
        addSubview(table)
        table.noEdgeEffects()

        refreshLanguages()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc func activate() {
        editor.isActive = true
        delegate?.translateActivated(editor)
    }

    // MARK: Languages

    private func refreshLanguages() {
        let fromTitle: String
        if let from {
            fromTitle = from
        } else if let detected {
            fromTitle = "\(detected) (auto)"
        } else {
            fromTitle = "Detect language"
        }
        fromButton.configuration?.attributedTitle = Self.title(fromTitle)
        toButton.configuration?.attributedTitle = Self.title(to)
        editor.placeholder = from.map { "Type in \($0)" } ?? "Type or paste text"
        // Detecting with nothing found yet: nothing to swap with.
        let canSwap = from != nil || detected != nil
        swapButton.isEnabled = canSwap
        swapButton.alpha = canSwap ? 1 : 0.35
        setNeedsLayout()
    }

    private static func title(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        a.font = .systemFont(ofSize: 15.5, weight: .medium)
        return a
    }

    private func swap() {
        guard let source = from ?? detected else { return }
        let target = to
        to = source
        from = target
        detected = nil
        save()
        refreshLanguages()
        retranslate()
    }

    private func startPicking(_ side: Side) {
        picking = side
        pickHeader.set(title: side == .from ? "Translate from" : "Translate to", image: nil, back: true)
        editor.isActive = false
        table.reloadData()
        table.setContentOffset(.zero, animated: false)
        setNeedsLayout()
        delegate?.translateLayoutChanged()
    }

    /// QA screenshots: the list open on one side.
    func debugPick(_ side: Side) { startPicking(side) }

    private func stopPicking() {
        picking = nil
        setNeedsLayout()
        delegate?.translateLayoutChanged()
        activate()
    }

    private func pick(_ language: String?, for side: Side) {
        if side == .from {
            from = language
            detected = nil
            if language == to { to = Self.other(than: to) }
        } else if let language {
            to = language
            if language == from { from = nil }
        }
        if let language {
            var recent = SettingsStore.current.translateRecent ?? []
            recent.removeAll { $0 == language }
            recent.insert(language, at: 0)
            SettingsStore.update { $0.translateRecent = Array(recent.prefix(5)) }
        }
        save()
        refreshLanguages()
        stopPicking()
        retranslate()
    }

    /// Translations go to `language` (a recommended action's "Spanish").
    func translate(into language: String) {
        to = language
        if from == language { from = nil }
        save()
        refreshLanguages()
        retranslate()
    }

    private static func other(than language: String) -> String {
        let pair = BackendClient.translatePair
        return language == pair.primary ? pair.secondary : pair.primary
    }

    private func save() {
        let f = from, t = to
        SettingsStore.update { $0.translateFrom = f; $0.translateTo = t }
    }

    // MARK: Translating

    private func textChanged(_ text: String) {
        pending?.cancel()
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty {
            // Emptied the box: what it wrote leaves the message too.
            asked = ""
            spinner.stopAnimating()
            if !written.isEmpty, delegate?.translateWrite("", replacing: written) == true { written = "" }
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.request(text) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func retranslate() {
        asked = ""
        if !editor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { request(editor.text) }
    }

    private func request(_ text: String) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, typed != asked else { return }
        asked = typed
        spinner.startAnimating()
        let target = to
        // The space after the last word stays after its translation.
        let trailing = text.last?.isWhitespace == true ? " " : ""
        delegate?.translateRequest(typed, target: target) { [weak self] result in
            guard let self, self.asked == typed, self.to == target else { return }
            self.spinner.stopAnimating()
            guard let result else { return }
            if self.from == nil, result.detected != "Unknown", result.detected != self.detected {
                self.detected = result.detected
                self.refreshLanguages()
            }
            let out = result.text + trailing
            if self.delegate?.translateWrite(out, replacing: self.written) == true {
                self.written = out
            } else {
                // The message moved on (sent, or the caret went elsewhere):
                // start again from wherever it is now.
                self.written = ""
                if self.delegate?.translateWrite(out, replacing: "") == true { self.written = out }
            }
        }
    }

    /// Return: done. The translation stays in the message.
    func finish() {
        pending?.cancel()
        delegate?.translateClosed()
    }

    // MARK: Language list

    static let languages = [
        "Afrikaans", "Arabic", "Bengali", "Bulgarian", "Catalan", "Chinese (Simplified)",
        "Chinese (Traditional)", "Croatian", "Czech", "Danish", "Dutch", "English", "Estonian",
        "Filipino", "Finnish", "French", "German", "Greek", "Gujarati", "Hebrew", "Hindi",
        "Hungarian", "Indonesian", "Italian", "Japanese", "Kannada", "Korean", "Latvian",
        "Lithuanian", "Malay", "Malayalam", "Marathi", "Nepali", "Norwegian", "Persian", "Polish",
        "Portuguese", "Punjabi", "Romanian", "Russian", "Serbian", "Slovak", "Slovenian",
        "Spanish", "Swahili", "Swedish", "Tamil", "Telugu", "Thai", "Turkish", "Ukrainian",
        "Urdu", "Vietnamese",
    ]

    /// Rows of the list: (title, the language it picks, nil = detect).
    private var sections: [(String?, [(String, String?)])] {
        guard let picking else { return [] }
        var out: [(String?, [(String, String?)])] = []
        if picking == .from { out.append((nil, [("Detect language", nil)])) }
        let pair = BackendClient.translatePair
        var recent = SettingsStore.current.translateRecent ?? []
        for l in [pair.primary, pair.secondary] where !recent.contains(l) { recent.append(l) }
        out.append(("Recent", recent.prefix(5).map { ($0, $0) }))
        out.append(("All languages", Self.languages.map { ($0, $0) }))
        return out
    }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].1.count
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { 44 }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        sections[section].0 == nil ? 0 : 30
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = sections[section].0 else { return nil }
        let v = UIView()
        v.backgroundColor = Glass.touchableGrid
        let l = UILabel(frame: CGRect(x: 20, y: 8, width: 300, height: 18))
        l.text = title.uppercased()
        l.font = .systemFont(ofSize: 12, weight: .semibold)
        l.textColor = Glass.textSecondary
        v.addSubview(l)
        return v
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "lang", for: indexPath)
        let (title, language) = sections[indexPath.section].1[indexPath.row]
        var cfg = cell.defaultContentConfiguration()
        cfg.text = title
        cfg.textProperties.font = .systemFont(ofSize: 16)
        cfg.textProperties.color = Glass.textPrimary
        cfg.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        cell.contentConfiguration = cfg
        cell.backgroundColor = Glass.touchableGrid
        let chosen = picking == .from ? from : to
        let isChosen = picking == .from ? (language == chosen) : (language == to)
        cell.accessoryType = isChosen ? .checkmark : .none
        cell.tintColor = Glass.accentPrimary
        cell.accessibilityIdentifier = "translate:lang:\(language ?? "detect")"
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard let side = picking else { return }
        pick(sections[indexPath.section].1[indexPath.row].1, for: side)
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let listing = picking != nil
        card.isHidden = listing
        pickHeader.isHidden = !listing
        table.isHidden = !listing
        if listing {
            pickHeader.frame = CGRect(x: 0, y: 0, width: w, height: ToolChrome.headerHeight)
            table.frame = CGRect(x: 0, y: ToolChrome.headerHeight, width: w,
                                 height: max(0, bounds.height - ToolChrome.headerHeight))
            spinner.stopAnimating()
            return
        }
        card.frame = CGRect(x: 10, y: 8, width: w - 20, height: Self.langRowHeight + Self.boxRowHeight)
        let cw = card.bounds.width
        let lh = Self.langRowHeight
        // Detect language ⇄ Spanish, each half a tap away from its list.
        let swapW: CGFloat = 52
        let half = floor((cw - swapW) / 2)
        fromButton.frame = CGRect(x: 0, y: 0, width: half, height: lh)
        swapButton.frame = CGRect(x: half, y: 0, width: swapW, height: lh)
        toButton.frame = CGRect(x: half + swapW, y: 0, width: cw - half - swapW, height: lh)
        let px = 1 / UIScreen.main.scale
        line.frame = CGRect(x: 0, y: lh - px, width: cw, height: px)
        // ← and the box.
        closeButton.frame = CGRect(x: 4, y: lh, width: 44, height: Self.boxRowHeight)
        editor.frame = CGRect(x: 44, y: lh + 4, width: cw - 44 - 36, height: Self.boxRowHeight - 8)
        editor.trailingInset = 4
        spinner.center = CGPoint(x: cw - 22, y: lh + Self.boxRowHeight / 2)
    }
}
