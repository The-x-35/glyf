import UIKit

protocol UpiPaySurfaceDelegate: AnyObject {
    /// A field opened or closed: the keys come and go with it.
    func upiLayoutChanged()
    /// Pay switched to crypto.
    func upiSwitchToCrypto()
    /// Open the person's UPI app with the payment on it: the links in
    /// order until one opens; false when none did (the app isn't there).
    func upiOpen(_ urls: [URL], completion: @escaping (Bool) -> Void)
}

/// Pay → UPI (Arpit, 2026-12-13: "pay will have upi and crypto option").
/// Who (a UPI ID typed with the keys, pasted, or one saved in the vault),
/// how much and a note, then the person's UPI app: GPay, PhonePe, Paytm or
/// any other. The ID is copied as the app opens, because apps decline a
/// pre-filled payment to a personal ID (UpiLink). Only in India.
final class UpiPaySurface: UIView {

    enum Field { case id, amount, note }

    weak var delegate: UpiPaySurfaceDelegate?

    /// What the form adds to the keyboard's height, so the app buttons sit
    /// under the note instead of over it.
    static let extraHeight: CGFloat = 40

    /// The strip over the keys while a field is typed.
    static let editStripHeight: CGFloat = 64
    private(set) var editing: Field?
    var editStripHeight: CGFloat? { editing == nil ? nil : Self.editStripHeight }
    var activeEditor: InlineEditor? { editing == nil ? nil : editor }
    var wantsDecimalPad: Bool { editing == .amount }

    private var upiID = ""
    private var amount = ""
    private var note = ""

    private let modeControl = UISegmentedControl(items: ["UPI", "Crypto"])
    private let idRow = UpiRow(icon: "at", title: "UPI ID")
    private let amountRow = UpiRow(icon: "indianrupeesign", title: "Amount")
    private let noteRow = UpiRow(icon: "text.bubble", title: "Note")
    private let pasteButton = UIButton(type: .system)
    /// Says when the app picked isn't on the phone.
    private let problemLabel = UILabel()
    private var savedButtons: [UIButton] = []
    private var appButtons: [UIButton] = []
    // Edit strip
    private let editor = InlineEditor(placeholder: "")
    private let doneButton = UIButton(type: .system)

    init(prefillID: String? = nil, prefillAmount: String? = nil) {
        super.init(frame: .zero)
        backgroundColor = Glass.touchableGrid
        upiID = prefillID ?? ""
        amount = prefillAmount ?? ""

        modeControl.selectedSegmentIndex = 0
        modeControl.accessibilityIdentifier = "upi:mode"
        modeControl.addAction(UIAction { [weak self] _ in
            guard let self, self.modeControl.selectedSegmentIndex == 1 else { return }
            self.delegate?.upiSwitchToCrypto()
        }, for: .valueChanged)
        addSubview(modeControl)

        for (row, field) in [(idRow, Field.id), (amountRow, .amount), (noteRow, .note)] {
            row.addAction(UIAction { [weak self] _ in self?.edit(field) }, for: .touchUpInside)
            addSubview(row)
        }
        idRow.accessibilityIdentifier = "upi:id"
        amountRow.accessibilityIdentifier = "upi:amount"
        noteRow.accessibilityIdentifier = "upi:note"

        pasteButton.setTitle("Paste", for: .normal)
        pasteButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        pasteButton.tintColor = Glass.accentPrimary
        pasteButton.accessibilityIdentifier = "upi:paste"
        pasteButton.addAction(UIAction { [weak self] _ in self?.pasteID() }, for: .touchUpInside)
        addSubview(pasteButton)

        // UPI IDs kept in the vault, one tap each.
        for field in VaultStore.shared.load().fields where field.kind == "upi" && UpiLink.isValidID(field.value) {
            let b = UIButton(type: .system)
            b.setTitle(field.value, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 12, weight: .medium)
            b.tintColor = Glass.textPrimary
            b.backgroundColor = Glass.fillKeyFn
            b.layer.cornerRadius = 12
            b.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
            b.addAction(UIAction { [weak self] _ in self?.upiID = field.value; self?.refresh() }, for: .touchUpInside)
            savedButtons.append(b)
            addSubview(b)
            if savedButtons.count == 2 { break }
        }

        for app in [UpiLink.App.gpay, .phonepe, .paytm] as [UpiLink.App?] + [nil] {
            let b = UIButton(type: .system)
            b.setTitle(app?.title ?? "Other app", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
            b.setTitleColor(.white, for: .normal)
            b.backgroundColor = app == nil ? Glass.textSecondary : Glass.accentPrimary
            b.layer.cornerRadius = 14
            b.accessibilityIdentifier = "upi:app:\(app?.rawValue ?? "other")"
            b.addAction(UIAction { [weak self] _ in self?.pay(app) }, for: .touchUpInside)
            appButtons.append(b)
            addSubview(b)
        }

        problemLabel.font = .systemFont(ofSize: 13, weight: .medium)
        problemLabel.textColor = .systemRed
        problemLabel.textAlignment = .right
        problemLabel.adjustsFontSizeToFitWidth = true
        problemLabel.minimumScaleFactor = 0.8
        problemLabel.accessibilityIdentifier = "upi:problem"
        addSubview(problemLabel)

        editor.onChange = { [weak self] text in self?.editorChanged(text) }
        addSubview(editor)
        doneButton.setTitle("Done", for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        doneButton.setTitleColor(.white, for: .normal)
        doneButton.backgroundColor = Glass.imBlue
        doneButton.layer.cornerRadius = 16
        doneButton.accessibilityIdentifier = "upi:done"
        doneButton.addAction(UIAction { [weak self] _ in self?.endEditing() }, for: .touchUpInside)
        addSubview(doneButton)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// India only: the region the app knows, or the phone's.
    static var available: Bool {
        (SettingsStore.current.region ?? Locale.current.region?.identifier ?? "").uppercased() == "IN"
    }

    // MARK: Editing

    private func edit(_ field: Field) {
        editing = field
        editor.placeholder = field == .id ? "name@bank" : field == .amount ? "0" : "What it's for"
        editor.setText(field == .id ? upiID : field == .amount ? amount : note)
        refresh()
        delegate?.upiLayoutChanged()
    }

    func endEditing() {
        guard editing != nil else { return }
        editing = nil
        refresh()
        delegate?.upiLayoutChanged()
    }

    private func editorChanged(_ text: String) {
        switch editing {
        case .id?: upiID = text.trimmingCharacters(in: .whitespaces)
        case .amount?: amount = text
        case .note?: note = text
        case nil: break
        }
    }

    private func pasteID() {
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        // A pasted upi:// link fills everything it carries.
        if let comps = URLComponents(string: text), comps.scheme?.lowercased() == "upi" {
            let q = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            upiID = q["pa"] ?? upiID
            if let am = q["am"] { amount = am }
            if let tn = q["tn"] { note = tn }
        } else if UpiLink.isValidID(text) {
            upiID = text
        }
        refresh()
    }

    private func pay(_ app: UpiLink.App?) {
        guard UpiLink.isValidID(upiID) else { edit(.id); return }
        problem = nil
        // The ID goes with the person: an app that refuses a pre-filled
        // payment to a personal ID still takes a paste (UpiLink).
        UIPasteboard.general.string = upiID
        ClipboardStore.ignoreNextChange()
        let urls = UpiLink.urls(app, id: upiID, amount: amount, note: note)
        guard !urls.isEmpty else { return }
        delegate?.upiOpen(urls) { [weak self] opened in
            guard !opened else { return }
            self?.problem = app.map { "\($0.title) isn't on this phone" } ?? "No UPI app on this phone"
        }
    }

    /// The line over the app buttons when an app didn't open.
    private(set) var problem: String? {
        get { problemLabel.text }
        set { problemLabel.text = newValue; problemLabel.isHidden = newValue == nil; setNeedsLayout() }
    }

    private func refresh() {
        idRow.value = upiID.isEmpty ? nil : upiID
        amountRow.value = UpiLink.amount(amount).map { "₹" + $0 }
        noteRow.value = note.isEmpty ? nil : note
        let ok = UpiLink.isValidID(upiID)
        for b in appButtons { b.alpha = ok ? 1 : 0.45 }
        let isEditing = editing != nil
        for v in [modeControl, idRow, amountRow, noteRow, pasteButton] as [UIView] { v.isHidden = isEditing }
        problemLabel.isHidden = isEditing || problemLabel.text == nil
        savedButtons.forEach { $0.isHidden = isEditing }
        appButtons.forEach { $0.isHidden = isEditing }
        editor.isHidden = !isEditing
        doneButton.isHidden = !isEditing
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, pad: CGFloat = 12
        if editing != nil {
            let doneW: CGFloat = 64
            doneButton.frame = CGRect(x: w - pad - doneW, y: 15, width: doneW, height: 34)
            editor.frame = CGRect(x: pad, y: 12, width: doneButton.frame.minX - pad - 8, height: 40)
            return
        }
        modeControl.frame = CGRect(x: pad, y: 6, width: 170, height: 28)
        problemLabel.frame = CGRect(x: modeControl.frame.maxX + 8, y: 6, width: w - modeControl.frame.maxX - 8 - pad, height: 28)
        var y: CGFloat = 40
        let rowH: CGFloat = 38
        idRow.frame = CGRect(x: pad, y: y, width: w - 2 * pad - 60, height: rowH)
        pasteButton.frame = CGRect(x: w - pad - 56, y: y, width: 56, height: rowH)
        y += rowH + 4
        if !savedButtons.isEmpty {
            var x = pad
            for b in savedButtons {
                let bw = min(b.intrinsicContentSize.width, (w - 2 * pad - 8) / 2)
                b.frame = CGRect(x: x, y: y, width: bw, height: 24)
                x += bw + 8
            }
            y += 30
        }
        amountRow.frame = CGRect(x: pad, y: y, width: w - 2 * pad, height: rowH); y += rowH + 4
        noteRow.frame = CGRect(x: pad, y: y, width: w - 2 * pad, height: rowH); y += rowH + 8
        let gap: CGFloat = 8
        let bw = (w - 2 * pad - gap * 3) / 4
        for (i, b) in appButtons.enumerated() {
            b.frame = CGRect(x: pad + CGFloat(i) * (bw + gap), y: min(y, bounds.height - 46), width: bw, height: 40)
        }
    }
}

/// One tappable line: an icon, what it is, and its value or a prompt.
private final class UpiRow: UIControl {
    private let iconView: UIImageView
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    var value: String? { didSet { render() } }

    init(icon: String, title: String) {
        iconView = UIImageView(image: UIImage(systemName: icon))
        super.init(frame: .zero)
        backgroundColor = Glass.fillKey
        layer.cornerRadius = 12
        iconView.tintColor = Glass.textSecondary
        iconView.contentMode = .scaleAspectFit
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 14, weight: .medium)
        titleLabel.textColor = Glass.textSecondary
        valueLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        valueLabel.textAlignment = .right
        valueLabel.lineBreakMode = .byTruncatingMiddle
        for v in [iconView, titleLabel, valueLabel] { v.isUserInteractionEnabled = false; addSubview(v) }
        render()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func render() {
        valueLabel.text = value ?? "Add"
        valueLabel.textColor = value == nil ? Glass.accentPrimary : Glass.textPrimary
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        iconView.frame = CGRect(x: 10, y: (h - 18) / 2, width: 18, height: 18)
        titleLabel.frame = CGRect(x: 36, y: 0, width: 80, height: h)
        valueLabel.frame = CGRect(x: 120, y: 0, width: bounds.width - 132, height: h)
    }
}
