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

        /// The iPhone's scheme and path for a payment in this app.
        var iosPrefix: String {
            switch self {
            case .gpay: return "gpay://upi/pay"
            case .phonepe: return "phonepe://pay"
            case .paytm: return "paytmmp://pay"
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

    /// The query every app reads: pa, pn, am, cu, tn; empty ones left out.
    static func query(id: String, name: String?, amount: String?, note: String?) -> String {
        var items: [(String, String)] = [("pa", id)]
        if let name, !name.isEmpty { items.append(("pn", name)) }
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
        let q = query(id: id, name: name, amount: amount, note: note)
        return URL(string: (app?.iosPrefix ?? "upi://pay") + "?" + q)
    }
}
