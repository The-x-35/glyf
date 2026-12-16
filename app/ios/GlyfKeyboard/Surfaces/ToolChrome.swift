import UIKit

/// The look every typed tool shares (Ask Glyf, Translate, Shorten link,
/// Search), taken from the GIF board Arpit likes (16 Dec): a header that
/// says which tool this is, then one big box the keys type into, the keys
/// live underneath.
enum ToolChrome {
    /// The header row: close or back, the tool's mark and name.
    static let headerHeight: CGFloat = 42
    /// The box row under it.
    static let fieldHeight: CGFloat = 50
    /// The box itself.
    static let boxHeight: CGFloat = 40

    /// A round button for the header's left end.
    static func roundButton(symbol: String, id: String, label: String) -> UIButton {
        let b = UIButton(type: .system)
        b.setImage(UIImage(systemName: symbol), for: .normal)
        b.setPreferredSymbolConfiguration(.init(pointSize: 13, weight: .bold), forImageIn: .normal)
        b.tintColor = Glass.textPrimary
        b.backgroundColor = Glass.fillSoft
        b.layer.cornerCurve = .continuous
        b.accessibilityIdentifier = id
        b.accessibilityLabel = label
        return b
    }

    /// A filled pill button (Shorten, Insert).
    static func pillButton(_ title: String, id: String, filled: Bool = true) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        b.setTitleColor(filled ? .white : Glass.textPrimary, for: .normal)
        b.backgroundColor = filled ? Glass.accentPrimary : Glass.surfaceCard
        b.layer.cornerCurve = .continuous
        b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        b.accessibilityIdentifier = id
        return b
    }
}

/// The header row: ✕ (or ‹) on the left, the tool's mark and name, and an
/// optional view on the right.
final class ToolHeader: UIView {
    let closeButton: UIButton
    private let mark = UIImageView()
    let titleLabel = UILabel()
    var trailing: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let trailing { addSubview(trailing) }
            setNeedsLayout()
        }
    }

    init(title: String, image: UIImage?, back: Bool = false, id: String) {
        closeButton = ToolChrome.roundButton(symbol: back ? "chevron.left" : "xmark",
                                             id: "\(id):close", label: back ? "Back" : "Close")
        super.init(frame: .zero)
        addSubview(closeButton)
        mark.image = image
        mark.contentMode = .scaleAspectFit
        mark.tintColor = Glass.accentPrimary
        addSubview(mark)
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = Glass.textPrimary
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(title: String, image: UIImage?, back: Bool) {
        titleLabel.text = title
        mark.image = image
        closeButton.setImage(UIImage(systemName: back ? "chevron.left" : "xmark"), for: .normal)
        closeButton.accessibilityLabel = back ? "Back" : "Close"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        let d: CGFloat = 30
        closeButton.frame = CGRect(x: 10, y: (h - d) / 2, width: d, height: d)
        closeButton.layer.cornerRadius = d / 2
        var x = closeButton.frame.maxX + 10
        if mark.image != nil {
            mark.isHidden = false
            mark.frame = CGRect(x: x, y: (h - 20) / 2, width: 20, height: 20)
            x = mark.frame.maxX + 8
        } else {
            mark.isHidden = true
        }
        var right = bounds.width - 10
        if let trailing {
            let s = trailing.intrinsicContentSize
            let w = s.width > 0 ? s.width : trailing.bounds.width
            trailing.frame = CGRect(x: right - w, y: (h - 30) / 2, width: w, height: 30)
            right = trailing.frame.minX - 8
        }
        titleLabel.frame = CGRect(x: x, y: 0, width: max(0, right - x), height: h)
    }
}
