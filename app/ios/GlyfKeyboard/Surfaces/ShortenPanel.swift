import UIKit

protocol ShortenPanelDelegate: AnyObject {
    func shortenClosed()
    func shortenActivated(_ editor: InlineEditor)
    /// The short link goes into the message and the panel closes.
    func shortenDone(_ short: String)
}

/// Shorten link with nothing to shorten opens this instead of a toast
/// (Arpit, 16 Dec: "open me a link shortener with a text box where I can
/// enter the link"): Gboard's card, ← then the box, Paste or Shorten at its
/// end; the short link goes into the message.
final class ShortenPanel: UIView {

    weak var delegate: ShortenPanelDelegate?

    static let rowHeight: CGFloat = 48
    static var stripHeight: CGFloat { 8 + rowHeight + 8 }

    private let card = UIView()
    private let closeButton = UIButton(type: .system)
    let editor = InlineEditor(placeholder: "Paste or type a link to shorten")
    private let shortenButton = ToolChrome.pillButton("Shorten", id: "shorten:go")
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var paste: UIPasteControl?
    private(set) var working = false

    init(pasteTarget: UIResponder?, prefill: String?) {
        super.init(frame: .zero)
        backgroundColor = Glass.touchableGrid
        accessibilityIdentifier = "shorten:panel"

        card.backgroundColor = Glass.surfaceCard
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        addSubview(card)

        closeButton.setImage(UIImage(systemName: "arrow.left"), for: .normal)
        closeButton.setPreferredSymbolConfiguration(.init(pointSize: 17, weight: .medium), forImageIn: .normal)
        closeButton.tintColor = Glass.textPrimary
        closeButton.accessibilityIdentifier = "shorten:close"
        closeButton.accessibilityLabel = "Close"
        closeButton.addAction(UIAction { [weak self] _ in self?.delegate?.shortenClosed() }, for: .touchUpInside)
        card.addSubview(closeButton)

        editor.accessibilityIdentifier = "shorten:box"
        editor.showsEnd = true
        editor.useFlatStyle()
        editor.onChange = { [weak self] _ in self?.changed() }
        editor.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(activate)))
        card.addSubview(editor)

        shortenButton.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        card.addSubview(shortenButton)
        spinner.hidesWhenStopped = true
        spinner.color = .white
        shortenButton.addSubview(spinner)

        // Apple's own Paste button: the tap is the permission, so no
        // "Allow Paste?" ever shows.
        let cfg = UIPasteControl.Configuration()
        cfg.displayMode = .iconAndLabel
        cfg.cornerStyle = .capsule
        let p = UIPasteControl(configuration: cfg)
        p.target = pasteTarget
        p.accessibilityIdentifier = "shorten:paste"
        card.addSubview(p)
        paste = p

        if let prefill { editor.setText(prefill) }
        changed()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc func activate() {
        editor.isActive = true
        delegate?.shortenActivated(editor)
    }

    /// What Paste brought in.
    func pasted(_ text: String) {
        editor.setText(text.trimmingCharacters(in: .whitespacesAndNewlines))
        activate()
    }

    /// The box's words as a link, if they are one.
    static func link(in typed: String) -> String? { LinkShortener.typedLink(typed) }

    private func changed() {
        let empty = editor.text.isEmpty
        paste?.isHidden = !empty
        shortenButton.isHidden = empty
        let ready = Self.link(in: editor.text) != nil && !working
        shortenButton.isEnabled = ready
        shortenButton.alpha = ready ? 1 : 0.4
        editor.placeholder = "Paste or type a link to shorten"
        setNeedsLayout()
    }

    /// Shorten (or Return).
    func submit() {
        guard let link = Self.link(in: editor.text), !working else { return }
        working = true
        shortenButton.setTitle("", for: .normal)
        spinner.startAnimating()
        LinkShortener.shorten(link) { [weak self] short in
            guard let self else { return }
            self.working = false
            self.spinner.stopAnimating()
            self.shortenButton.setTitle("Shorten", for: .normal)
            guard let short else {
                // Said in the box, where the eyes are, not in a toast.
                self.editor.clear()
                self.changed()
                self.editor.placeholder = "Couldn't shorten that link. Try again"
                return
            }
            self.delegate?.shortenDone(short)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = Self.rowHeight
        card.frame = CGRect(x: 10, y: 8, width: w - 20, height: h)
        let cw = card.bounds.width
        closeButton.frame = CGRect(x: 4, y: 0, width: 44, height: h)
        var right = cw - 6
        if let paste, !paste.isHidden {
            let size = ClipboardPanel.pasteSize(paste)
            paste.frame = CGRect(x: right - size.width, y: (h - size.height) / 2,
                                 width: size.width, height: size.height)
            right = paste.frame.minX - 6
        }
        if !shortenButton.isHidden {
            let bw: CGFloat = 92, bh: CGFloat = 36
            shortenButton.frame = CGRect(x: right - bw, y: (h - bh) / 2, width: bw, height: bh)
            shortenButton.layer.cornerRadius = bh / 2
            spinner.center = CGPoint(x: bw / 2, y: bh / 2)
            right = shortenButton.frame.minX - 6
        }
        editor.frame = CGRect(x: 44, y: 4, width: max(0, right - 44), height: h - 8)
        editor.trailingInset = 4
    }
}
