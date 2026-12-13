import UIKit

/// g menu → Calculator (Arpit, 2026-12-13: "add a app in glyf for calculator
/// too, scientific and simple calc with a toggle"). It takes the keys'
/// place: the sum as typed and its answer live above a pad, Simple or
/// Scientific by the toggle (remembered), and Insert puts the answer in the
/// message. Free on every plan. The arithmetic is Engine/CalcEngine.swift.
final class CalculatorSurface: UIView, UIInputViewAudioFeedback {

    /// The answer (or the sum, while it has none) for the message.
    var onInsert: ((String) -> Void)?

    var enableInputClicksWhenVisible: Bool { true }

    private(set) var expression = ""
    /// After =, the answer stands; a digit starts afresh, an operator goes on.
    private var justEvaluated = false
    private var scientific = SettingsStore.current.calcMode == "scientific"
    private var degrees = SettingsStore.current.calcDegrees ?? true
    private var second = false

    private let modeControl = UISegmentedControl(items: ["Simple", "Scientific"])
    private let angleButton = UIButton(type: .system)
    private let insertButton = UIButton(type: .system)
    private let expressionLabel = UILabel()
    private let resultLabel = UILabel()
    private var keys: [[CalcKey]] = []

    init() {
        super.init(frame: .zero)
        backgroundColor = Glass.touchableGrid

        modeControl.selectedSegmentIndex = scientific ? 1 : 0
        modeControl.accessibilityIdentifier = "calc:mode"
        modeControl.addAction(UIAction { [weak self] _ in self?.setScientific(self?.modeControl.selectedSegmentIndex == 1) }, for: .valueChanged)
        addSubview(modeControl)

        angleButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        angleButton.tintColor = Glass.textPrimary
        angleButton.accessibilityIdentifier = "calc:angle"
        angleButton.addAction(UIAction { [weak self] _ in self?.toggleAngle() }, for: .touchUpInside)
        addSubview(angleButton)

        insertButton.setTitle("Insert", for: .normal)
        insertButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        insertButton.setTitleColor(.white, for: .normal)
        insertButton.backgroundColor = Glass.accentPrimary
        insertButton.layer.cornerRadius = 15
        insertButton.accessibilityIdentifier = "calc:insert"
        insertButton.addAction(UIAction { [weak self] _ in self?.insert() }, for: .touchUpInside)
        addSubview(insertButton)

        expressionLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        expressionLabel.textColor = Glass.textSecondary
        expressionLabel.textAlignment = .right
        expressionLabel.lineBreakMode = .byTruncatingHead
        expressionLabel.accessibilityIdentifier = "calc:expression"
        resultLabel.font = .monospacedDigitSystemFont(ofSize: 28, weight: .semibold)
        resultLabel.textColor = Glass.textPrimary
        resultLabel.textAlignment = .right
        resultLabel.adjustsFontSizeToFitWidth = true
        resultLabel.minimumScaleFactor = 0.5
        resultLabel.accessibilityIdentifier = "calc:result"
        addSubview(expressionLabel)
        addSubview(resultLabel)

        buildKeys()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Keys

    private static let simpleRows: [[String]] = [
        ["C", "⌫", "%", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "−"],
        ["1", "2", "3", "+"],
        ["±", "0", ".", "="],
    ]

    private var scientificRows: [[String]] {
        [
            second ? ["asin", "acos", "atan"] : ["sin", "cos", "tan"],
            ["ln", "log", "√"],
            ["x²", "xʸ", "!"],
            ["π", "e", "1/x"],
            ["2nd", "(", ")"],
        ]
    }

    private func buildKeys() {
        keys.flatMap { $0 }.forEach { $0.removeFromSuperview() }
        keys = []
        for (r, row) in Self.simpleRows.enumerated() {
            let sci = scientific ? scientificRows[r] : []
            keys.append((sci + row).map { label in
                let k = CalcKey(label: label, kind: Self.kind(of: label))
                k.isOn = label == "2nd" && second
                k.addAction(UIAction { [weak self] _ in self?.tap(label) }, for: .touchUpInside)
                addSubview(k)
                return k
            })
        }
        setNeedsLayout()
    }

    private static func kind(of label: String) -> CalcKey.Kind {
        if label == "=" { return .equals }
        if label.count == 1, label.first!.isNumber || label == "." { return .digit }
        return .function
    }

    /// What the panel adds to the keyboard's height while it is up.
    static let extraHeight: CGFloat = 44

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 6
        let w = bounds.width, h = bounds.height
        modeControl.frame = CGRect(x: pad + 2, y: 5, width: min(190, w * 0.48), height: 28)
        insertButton.frame = CGRect(x: w - pad - 74, y: 4, width: 72, height: 30)
        angleButton.isHidden = !scientific
        angleButton.frame = CGRect(x: modeControl.frame.maxX + 6, y: 4, width: 44, height: 30)
        // The sum on the left, small; the answer on the right, big.
        let displayY: CGFloat = 38
        resultLabel.frame = CGRect(x: w * 0.4, y: displayY, width: w * 0.6 - pad - 6, height: 32)
        expressionLabel.frame = CGRect(x: pad + 6, y: displayY + 9, width: w * 0.4 - pad - 12, height: 18)
        expressionLabel.textAlignment = .left

        let gridTop = displayY + 36
        let rows = CGFloat(keys.count)
        let gap: CGFloat = 5
        let rowH = (h - gridTop - pad - gap * (rows - 1)) / rows
        for (r, row) in keys.enumerated() {
            let cols = CGFloat(row.count)
            let colW = (w - 2 * pad - gap * (cols - 1)) / cols
            for (c, key) in row.enumerated() {
                key.frame = CGRect(x: pad + CGFloat(c) * (colW + gap),
                                   y: gridTop + CGFloat(r) * (rowH + gap), width: colW, height: rowH)
            }
        }
    }

    // MARK: Input

    func tap(_ label: String) {
        UIDevice.current.playInputClick()
        switch label {
        case "C": expression = ""; justEvaluated = false
        case "⌫": deleteBack()
        case "=": equals()
        case "±": toggleSign()
        case "2nd": second.toggle(); buildKeys()
        case "x²": append("^2")
        case "xʸ": append("^")
        case "1/x": expression = expression.isEmpty ? "1÷" : "1÷(\(expression))"; justEvaluated = false
        case "sin", "cos", "tan", "asin", "acos", "atan", "ln", "log": append(label + "(")
        default: append(label)
        }
        refresh()
    }

    private func append(_ s: String) {
        if justEvaluated {
            justEvaluated = false
            // A digit after = starts a new sum; anything else carries on.
            if let f = s.first, f.isNumber || f == "." || f == "(" || "√πe".contains(f) || s.hasSuffix("(") {
                expression = ""
            }
        }
        expression += s
    }

    private func deleteBack() {
        justEvaluated = false
        for f in CalcEngine.functions where expression.hasSuffix(f + "(") {
            expression.removeLast(f.count + 1)
            return
        }
        if !expression.isEmpty { expression.removeLast() }
    }

    /// ± on the number at the end: a minus before it comes or goes.
    private func toggleSign() {
        justEvaluated = false
        var start = expression.endIndex
        while start > expression.startIndex {
            let prev = expression.index(before: start)
            guard expression[prev].isNumber || expression[prev] == "." else { break }
            start = prev
        }
        if start > expression.startIndex {
            let prev = expression.index(before: start)
            let beforeMinus = prev > expression.startIndex ? expression[expression.index(before: prev)] : nil
            if expression[prev] == "−", beforeMinus == nil || "+−×÷^(".contains(beforeMinus!) {
                expression.remove(at: prev)
                return
            }
        }
        expression.insert("−", at: start)
    }

    private func equals() {
        guard let v = CalcEngine.evaluate(expression, degrees: degrees), let shown = CalcEngine.format(v) else {
            if !expression.isEmpty { resultLabel.text = "Error" }
            return
        }
        lastSum = expression
        lastAnswer = shown
        // 2.5e10 carries on as 2.5×10^10: a bare e is Euler's number.
        expression = shown.replacingOccurrences(of: "e", with: "×10^")
            .replacingOccurrences(of: "-", with: "−")
        justEvaluated = true
    }

    /// The last answer as the display wrote it, for Insert.
    private var lastAnswer: String?

    /// The sum the last = answered, shown small above the answer.
    private var lastSum: String?

    private var answer: String? {
        CalcEngine.evaluate(expression, degrees: degrees).flatMap(CalcEngine.format)
    }

    private func refresh() {
        if justEvaluated {
            expressionLabel.text = (lastSum ?? "") + " ="
            resultLabel.text = lastAnswer ?? expression
        } else {
            expressionLabel.text = expression
            resultLabel.text = expression.isEmpty ? "0" : (answer ?? "")
        }
        insertButton.isEnabled = !expression.isEmpty
        insertButton.alpha = expression.isEmpty ? 0.45 : 1
        angleButton.setTitle(degrees ? "Deg" : "Rad", for: .normal)
    }

    private func insert() {
        guard !expression.isEmpty else { return }
        let text = justEvaluated ? (lastAnswer ?? expression) : (answer ?? expression)
        onInsert?(text.replacingOccurrences(of: "−", with: "-"))
    }

    private func setScientific(_ on: Bool) {
        scientific = on
        SettingsStore.update { $0.calcMode = on ? "scientific" : "simple" }
        buildKeys()
        refresh()
    }

    private func toggleAngle() {
        degrees.toggle()
        SettingsStore.update { $0.calcDegrees = degrees }
        refresh()
    }
}

/// One calculator key, drawn like the keyboard's own keys.
private final class CalcKey: UIControl {
    enum Kind { case digit, function, equals }

    let label: String
    private let kind: Kind
    private let title = UILabel()
    var isOn = false { didSet { updateFill() } }

    init(label: String, kind: Kind) {
        self.label = label
        self.kind = kind
        super.init(frame: .zero)
        layer.cornerRadius = Glass.radiusKey
        title.text = label
        title.textAlignment = .center
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.6
        title.font = kind == .digit ? .systemFont(ofSize: 22, weight: .regular)
            : .systemFont(ofSize: label.count > 2 ? 15 : 19, weight: .medium)
        title.textColor = kind == .equals ? .white : Glass.keyInk
        addSubview(title)
        accessibilityIdentifier = "calc:" + label
        accessibilityLabel = label
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        updateFill()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        title.frame = bounds.insetBy(dx: 3, dy: 0)
    }

    override var isHighlighted: Bool { didSet { updateFill() } }

    private func updateFill() {
        switch kind {
        case .equals:
            backgroundColor = Glass.accentPrimary.withAlphaComponent(isHighlighted ? 0.75 : 1)
        case .digit:
            backgroundColor = isHighlighted ? Glass.fillKeyPressed : Glass.fillKey
        case .function:
            backgroundColor = isOn ? Glass.accentPrimary.withAlphaComponent(0.25)
                : (isHighlighted ? Glass.fillKeyFnPressed : Glass.fillKeyFn)
        }
    }
}
