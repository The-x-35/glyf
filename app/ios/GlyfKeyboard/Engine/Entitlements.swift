import Foundation

/// What the free plan keeps (Arpit, 2026-12-13: "we are gonna move all
/// features to paid features now, only simple keyboard will be available
/// with calculator ... with 10 free ai runs a week", and the vault: "its
/// encrypted vault, so ppl know its better than pinning on clipboard").
/// Plus and Max unlock everything. The lists are shared/plans/features.json,
/// which Entitlements.kt and the tests read too; the server caps the AI runs.
enum Entitlements {
    static let freeTools: Set<String> = ["calculator", "vault", "settings", "ask", "rewrite"]
    static let freeFeatures: Set<String> = ["typing", "autocorrect", "prediction", "glide", "emoji"]

    /// Whether `plan` may use the tool or feature `id`. Anything not named
    /// free (a tool added later included) is paid.
    static func allows(plan: String?, _ id: String) -> Bool {
        if plan == "plus" || plan == "max" { return true }
        return freeTools.contains(id) || freeFeatures.contains(id)
    }

    /// The same, for the plan this keyboard was last told about.
    static func allows(_ id: String) -> Bool {
        allows(plan: SettingsStore.current.plan, id)
    }

    /// The name a locked tool goes by on the paywall card.
    static func title(_ id: String) -> String {
        switch id {
        case "dictation", "voice": return "Voice typing"
        case "glyfs", "boundKeys": return "My glyfs"
        case "tempmail": return "Temp mail"
        case "gifs": return "GIFs and stickers"
        case "stripChips": return "Smart answers"
        case "translateBar", "translate": return "Translate"
        case "aiSuggestions": return "AI suggestions"
        case "cashtags": return "Prices and charts"
        default: return id.prefix(1).uppercased() + id.dropFirst()
        }
    }
}
