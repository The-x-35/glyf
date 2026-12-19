import CryptoKit
import Foundation

/// What the free plan keeps (Arpit, 2026-12-13: "we are gonna move all
/// features to paid features now, only simple keyboard will be available
/// with calculator ... with 10 free ai runs a week", and the vault: "its
/// encrypted vault, so ppl know its better than pinning on clipboard").
/// Plus and Max unlock everything. The lists are shared/plans/features.json,
/// which Entitlements.kt and the tests read too; the server caps the AI runs.
enum Entitlements {
    /// Clipboard free too, for this TestFlight (Arpit, 16 Dec 2026).
    static let freeTools: Set<String> = ["calculator", "vault", "settings", "ask", "rewrite", "share", "clipboard"]
    static let freeFeatures: Set<String> = ["typing", "autocorrect", "prediction", "glide", "emoji", "cashtags"]
    /// Max's alone (Arpit, 19 Dec 2026: Plus $5 has every feature, Max $10
    /// adds your own AI, Talk to us and early access): features.json "max".
    static let maxOnly: Set<String> = ["byok", "talkToUs", "earlyAccess"]

    /// Whether `plan` may use the tool or feature `id`. Anything not named
    /// free (a tool added later included) is paid; the max list is Max's.
    static func allows(plan: String?, _ id: String) -> Bool {
        if maxOnly.contains(id) { return plan == "max" }
        if plan == "plus" || plan == "max" { return true }
        return freeTools.contains(id) || freeFeatures.contains(id)
    }

    /// The same, for the plan the server gave this keyboard (ServerPlan).
    /// The `plan` in the settings file is never read: anyone can write "max"
    /// there (Arpit, 15 Dec 2026: "It should always consider the server as
    /// the truth").
    static func allows(_ id: String) -> Bool {
        allows(plan: ServerPlan.current(deviceId: SettingsStore.current.deviceId), id)
    }

    /// Strip chips the free plan keeps: its own tools' (sums are the
    /// Calculator's, details the Vault's). Smart.Chip kinds as chipKind names
    /// them, before any ":".
    static let freeChipKinds: Set<String> = ["calc", "vault"]

    /// The tool a held key's glyf belongs to, for the plan check:
    /// "surface:vault" is the Vault, "connector:calendar" the Calendar, and a
    /// skill (anything else) is My glyfs.
    static func bindingTool(_ glyfId: String) -> String {
        switch glyfId {
        case "surface:translate-hud": return "translate"
        case "surface:tones": return "rewrite"
        case "surface:notes": return "vault"
        case "connector:meet", "connector:mockcal": return "calendar"
        case let id where id.hasPrefix("surface:"): return String(id.dropFirst("surface:".count))
        case let id where id.hasPrefix("connector:"): return String(id.dropFirst("connector:".count))
        default: return "glyfs"
        }
    }

    /// The name a locked tool goes by on the paywall card.
    static func title(_ id: String) -> String {
        switch id {
        case "dictation", "voice": return "Voice typing"
        case "glyfs", "boundKeys": return "My glyfs"
        case "tempmail": return "Temp mail"
        case "gifs": return "GIFs and stickers"
        case "stripChips": return "Smart answers"
        case "shorten": return "Shorten link"
        case "translateBar", "translate": return "Translate"
        case "aiSuggestions": return "AI suggestions"
        case "cashtags": return "Prices and charts"
        default: return id.prefix(1).uppercased() + id.dropFirst()
        }
    }
}


/// The plan as Glyf's server says it, asked every time the keyboard opens
/// (GET /meter/:deviceId, with the session). The answer heard this time is
/// kept in memory; its signed ticket (server/src/lib/planTicket.ts: ECDSA
/// P-256, for this phone, good for three days) is kept for when the keyboard
/// is offline, and only a ticket that checks out with the public key below
/// counts. Nothing heard and no good ticket: free.
enum ServerPlan {
    /// The public half of the server's PLAN_TICKET_KEY (SPKI DER, base64).
    static let publicKey = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEOb37T7Td6aqFN3mJIn4BsLr6FcKY/gQeGBcPnEIfzexCtEXmG63V6HRJoiPZh6bT6NTlO5u/jwcVZkmXfHvNpQ=="
    static let ticketKey = "glyf.planTicket"

    /// What the server said while this keyboard process has been running.
    private(set) static var live: String?
    /// The keyboard's own store, outside the App Group the app writes.
    static var store: UserDefaults = .standard

    /// The app's copy of the ticket (it asks the meter too, and a keyboard
    /// without Full Access has no network of its own).
    static var appTicket: () -> String? = { SettingsStore.current.planTicket }

    static func current(deviceId: String, now: Date = Date()) -> String {
        if let live { return live }
        // The newer of the two good tickets: the keyboard's or the app's.
        let good = [store.string(forKey: ticketKey), appTicket()]
            .compactMap { $0 }
            .compactMap { t in body(ofTicket: t, deviceId: deviceId, now: now) }
            .max { $0.iat < $1.iat }
        return good?.plan ?? "free"
    }

    /// The meter's answer: its plan for now, its ticket for later. Returns
    /// whether the plan the keyboard goes by changed.
    @discardableResult
    static func adopt(plan: String?, ticket: String?, deviceId: String, now: Date = Date()) -> Bool {
        let before = current(deviceId: deviceId, now: now)
        if let plan, ["free", "plus", "max"].contains(plan) { live = plan }
        if let ticket, Self.plan(inTicket: ticket, deviceId: deviceId, now: now) != nil {
            store.set(ticket, forKey: ticketKey)
        }
        return current(deviceId: deviceId, now: now) != before
    }

    /// For tests: forget what was heard.
    static func reset() {
        live = nil
        store.removeObject(forKey: ticketKey)
    }

    /// The plan inside a ticket signed by the server's key, for this phone,
    /// not run out; nil otherwise.
    static func plan(inTicket ticket: String, deviceId: String, now: Date = Date(),
                     key: String = publicKey) -> String? {
        body(ofTicket: ticket, deviceId: deviceId, now: now, key: key)?.plan
    }

    private static func body(ofTicket ticket: String, deviceId: String, now: Date,
                             key: String = publicKey) -> (plan: String, iat: Double)? {
        let parts = ticket.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let body = base64url(parts[0]), let sig = base64url(parts[1]),
              let keyData = Data(base64Encoded: key),
              let pub = try? P256.Signing.PublicKey(derRepresentation: keyData),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: sig),
              pub.isValidSignature(signature, for: Data(parts[0].utf8)),
              let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let p = obj["p"] as? String, ["free", "plus", "max"].contains(p),
              obj["d"] as? String == deviceId,
              let exp = (obj["exp"] as? NSNumber)?.doubleValue,
              exp > now.timeIntervalSince1970 * 1000
        else { return nil }
        return (p, (obj["iat"] as? NSNumber)?.doubleValue ?? 0)
    }

    private static func base64url(_ s: Substring) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}
