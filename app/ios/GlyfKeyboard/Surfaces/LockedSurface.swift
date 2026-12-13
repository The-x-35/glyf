import UIKit

/// What a Plus tool shows on the free plan (Arpit, 2026-12-13: "all paid
/// features with showing a paywall"): the tool's name, what free keeps, and
/// See plans, which opens the app's paywall. Entitlements says what's free.
final class LockedSurface: UIView {

    var onSeePlans: (() -> Void)?
    var onClose: (() -> Void)?

    private let icon = UIImageView(image: UIImage(systemName: "lock.fill"))
    private let titleLabel = UILabel()
    private let freeLabel = UILabel()
    private let plansButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)

    init(feature: String) {
        super.init(frame: .zero)
        backgroundColor = Glass.touchableGrid
        icon.tintColor = Glass.accentPrimary
        icon.contentMode = .scaleAspectFit
        titleLabel.text = "\(Entitlements.title(feature)) is in Plus"
        titleLabel.font = .systemFont(ofSize: 19, weight: .semibold)
        titleLabel.textColor = Glass.textPrimary
        titleLabel.textAlignment = .center
        titleLabel.accessibilityIdentifier = "locked:title"
        freeLabel.text = "Free has typing, Calculator, Vault and 10 AI runs a week"
        freeLabel.font = .systemFont(ofSize: 14)
        freeLabel.textColor = Glass.textSecondary
        freeLabel.textAlignment = .center
        freeLabel.numberOfLines = 2
        plansButton.setTitle("See plans", for: .normal)
        plansButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        plansButton.setTitleColor(.white, for: .normal)
        plansButton.backgroundColor = Glass.accentPrimary
        plansButton.layer.cornerRadius = 22
        plansButton.accessibilityIdentifier = "locked:plans"
        plansButton.addAction(UIAction { [weak self] _ in self?.onSeePlans?() }, for: .touchUpInside)
        closeButton.setTitle("Not now", for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        closeButton.tintColor = Glass.textSecondary
        closeButton.accessibilityIdentifier = "locked:close"
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        for v in [icon, titleLabel, freeLabel, plansButton, closeButton] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        var y = max(10, bounds.height / 2 - 100)
        icon.frame = CGRect(x: w / 2 - 14, y: y, width: 28, height: 28); y += 38
        titleLabel.frame = CGRect(x: 16, y: y, width: w - 32, height: 26); y += 30
        freeLabel.frame = CGRect(x: 24, y: y, width: w - 48, height: 40); y += 52
        plansButton.frame = CGRect(x: w / 2 - 110, y: y, width: 220, height: 44); y += 50
        closeButton.frame = CGRect(x: w / 2 - 80, y: y, width: 160, height: 34)
    }
}
