import Foundation
import CoreImage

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

    // MARK: Copied payments

    /// A payment someone copied: a bare UPI ID, or the upi://pay link a UPI
    /// QR holds (Arpit, 2026-12-13: "copying qr or upi id shud also show
    /// pay strip, like crypto address copying"). UpiLink.kt's parse.
    struct Payment: Equatable {
        var id: String
        var name: String? = nil
        /// Rupees with two decimals ("250.00"), as `amount(_:)` writes them.
        var amount: String? = nil
        var note: String? = nil
    }

    /// The payment in copied text, or nil. A bare ID counts only when it is
    /// the whole text (so "arpit@gmail.com" and "mail x@okaxis" don't); a
    /// link must be upi://pay with a valid pa; an amount in another currency
    /// is dropped; name and note keep 80 characters.
    static func parse(_ text: String) -> Payment? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isValidID(t) { return Payment(id: t) }
        guard t.lowercased().hasPrefix("upi://pay?"), let q = t.firstIndex(of: "?") else { return nil }
        var params: [String: String] = [:]
        for pair in t[t.index(after: q)...].split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard let key = kv.first?.lowercased(), !key.isEmpty, params[key] == nil else { continue }
            let raw = kv.count > 1 ? kv[1] : ""
            params[key] = (raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw)
                .trimmingCharacters(in: .whitespaces)
        }
        guard let id = params["pa"], isValidID(id) else { return nil }
        let cur = params["cu"]?.uppercased()
        let am = (cur == nil || cur == "INR") ? params["am"].flatMap(amount) : nil
        func short(_ s: String?) -> String? {
            guard let s, !s.isEmpty else { return nil }
            return String(s.prefix(80))
        }
        return Payment(id: id, name: short(params["pn"]), amount: am, note: short(params["tn"]))
    }

    /// The UPI payment in a copied QR picture, read on the phone (Core
    /// Image's QR detector; nothing leaves the phone).
    static func qrPayment(in image: CIImage) -> Payment? {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        for case let f as CIQRCodeFeature in detector?.features(in: image) ?? [] {
            if let text = f.messageString, let p = parse(text) { return p }
        }
        return nil
    }

    /// The strip's words for a copied payment: "Pay mom@okaxis · ₹250".
    static func chipLabel(_ p: Payment) -> String {
        guard let am = p.amount, let v = Double(am) else { return "Pay \(p.id)" }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.numberStyle = .decimal
        f.maximumFractionDigits = v == v.rounded() ? 0 : 2
        f.minimumFractionDigits = f.maximumFractionDigits
        return "Pay \(p.id) · ₹" + (f.string(from: NSNumber(value: v)) ?? am)
    }

    // MARK: Which apps to show

    /// The pay buttons: only the apps the Glyf app found on this phone
    /// (Arpit: "showing all is bad"), the person's pick first. nil when the
    /// app hasn't looked yet (the panel offers the phone's UPI app instead);
    /// empty when it looked and found none.
    static func shownApps(installed: [String]?, preferred: String?) -> [App]? {
        guard let installed else { return nil }
        var apps = App.allCases.filter { installed.contains($0.rawValue) }
        if let pick = preferred.flatMap(App.init(rawValue:)), let i = apps.firstIndex(of: pick) {
            apps.insert(apps.remove(at: i), at: 0)
        }
        return apps
    }
}
