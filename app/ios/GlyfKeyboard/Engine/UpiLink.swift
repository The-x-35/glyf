import Foundation

/// Paying by UPI from the keyboard (Arpit, 2026-12-13: "make txn here and
/// just go to gpay or other upi apps to approve"). Glyf never moves the
/// money: it builds the payment and the person approves it with their UPI
/// PIN in their own app. NPCI's circular OC 76A (Mar 2024) bars intent-based
/// P2P payments and the apps decline a pre-filled link to a personal UPI ID,
/// so the ID is copied too: if the app asks, the person pastes it. Merchant
/// IDs work straight through. On the iPhone each app has its own scheme and
/// nothing comes back to Glyf. UpiLink.kt is Android's twin.
enum UpiLink {

    enum App: String, CaseIterable {
        case gpay, phonepe, paytm

        var title: String {
            switch self {
            case .gpay: return "GPay"
            case .phonepe: return "PhonePe"
            case .paytm: return "Paytm"
            }
        }

        /// The iPhone's scheme and path for a payment in this app. Google's
        /// own iOS guide uses gpay://upi/pay; PhonePe and Paytm take the UPI
        /// path after their schemes (phonepe://, paytmmp://, as the payment
        /// gateways list them).
        var iosPrefix: String {
            switch self {
            case .gpay: return "gpay://upi/pay"
            case .phonepe: return "phonepe://pay"
            case .paytm: return "paytmmp://pay"
            }
        }

        /// Older schemes the same app still answers to, tried when the first
        /// one opens nothing: Google Pay was Tez, and gateways still call it
        /// tez://upi/pay.
        var iosAlternates: [String] {
            switch self {
            case .gpay: return ["tez://upi/pay"]
            case .phonepe, .paytm: return []
            }
        }
    }

    /// name@handle: 2–256 of letters, digits, dot, dash and underscore, then
    /// a handle of 2–64 letters (okaxis, ybl, paytm, upi…).
    static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9._-]{2,256}@[A-Za-z][A-Za-z0-9]{1,63}$"#, options: .regularExpression) != nil
    }

    /// The amount as UPI wants it: rupees with two decimals, nil when it
    /// isn't a positive amount.
    static func amount(_ text: String) -> String? {
        let cleaned = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "₹", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let v = Double(cleaned), v > 0, v < 10_000_000 else { return nil }
        return String(format: "%.2f", v)
    }

    /// The name the payee goes by when nobody typed one: NPCI's linking
    /// spec makes pn mandatory, and apps refuse a link without it, so the
    /// ID's own name part stands in ("mom@okaxis" → "mom").
    static func payeeName(_ name: String?, id: String) -> String {
        let typed = (name ?? "").trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty { return typed }
        return String(id.split(separator: "@").first ?? Substring(id))
    }

    /// The query every app reads: pa, pn (always, see payeeName), am, cu,
    /// tn; an empty amount or note is left out.
    static func query(id: String, name: String?, amount: String?, note: String?) -> String {
        var items: [(String, String)] = [("pa", id), ("pn", payeeName(name, id: id))]
        if let amount, let am = Self.amount(amount) { items.append(("am", am)) }
        items.append(("cu", "INR"))
        if let note, !note.isEmpty { items.append(("tn", note)) }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~@")
        return items.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }
            .joined(separator: "&")
    }

    /// The link for one app on the iPhone, or the generic upi://pay.
    static func url(_ app: App?, id: String, name: String? = nil, amount: String? = nil, note: String? = nil) -> URL? {
        urls(app, id: id, name: name, amount: amount, note: note).first
    }

    /// Every link to try for an app, in order: its scheme, then the older
    /// ones it still answers to (GPay's tez://). The generic upi://pay for
    /// "Other app".
    static func urls(_ app: App?, id: String, name: String? = nil, amount: String? = nil, note: String? = nil) -> [URL] {
        let q = query(id: id, name: name, amount: amount, note: note)
        let prefixes = app.map { [$0.iosPrefix] + $0.iosAlternates } ?? ["upi://pay"]
        return prefixes.compactMap { URL(string: $0 + "?" + q) }
    }
}
