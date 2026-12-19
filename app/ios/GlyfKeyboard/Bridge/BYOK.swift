import Foundation

/// Bring your own AI: when the person connected their own OpenRouter account
/// (or pasted an OpenAI, Anthropic or Gemini key, 16 Dec 2026)
/// in the app (Profile › AI provider), the app writes bridge/byok.json
/// `{"provider": "openrouter", "key": "sk-or-…"}` and every call to Glyf's
/// server carries the key as X-Glyf-OpenRouter-Key, so the server answers
/// that phone's AI on their account (server lib/byok.ts). Android's twin is
/// BackendClient.byokKey.
///
/// Max only (19 Dec 2026): the key goes out only while the server's plan
/// (ServerPlan) is Max; the server drops it for any other plan too.
enum BYOK {
    static let header = "X-Glyf-OpenRouter-Key"
    static let fileName = "byok.json"

    /// "sk-or-" and the key's own characters (the server's isOpenRouterKey).
    static func isOpenRouterKey(_ value: String) -> Bool {
        value.range(of: "^sk-or-[A-Za-z0-9._-]{8,256}$", options: .regularExpression) != nil
    }

    /// Whose key it is: OpenRouter, OpenAI, Anthropic or Google's Gemini API
    /// (16 Dec 2026; the server's byokProviderOf), nil for anything else.
    static func provider(of value: String) -> String? {
        let shapes: [(String, String)] = [
            ("openrouter", "^sk-or-[A-Za-z0-9._-]{8,256}$"),
            ("anthropic", "^sk-ant-[A-Za-z0-9._-]{8,256}$"),
            ("openai", "^sk-(?!or-|ant-)[A-Za-z0-9._-]{16,256}$"),
            ("gemini", "^(AIza[A-Za-z0-9_-]{30,60}|AQ\\.[A-Za-z0-9_.-]{20,160})$"),
        ]
        return shapes.first { value.range(of: $0.1, options: .regularExpression) != nil }?.0
    }

    /// The key in byok.json's bytes, or nil for anything else.
    static func key(fromJSON data: Data?) -> String? {
        guard let data,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let key = obj["key"] as? String,
              let provider = provider(of: key),
              (obj["provider"] as? String) == provider else { return nil }
        return key
    }

    /// The header to send, read from `dir`/byok.json; nil sends nothing.
    static func header(in dir: URL?) -> (name: String, value: String)? {
        guard let dir else { return nil }
        let data = try? Data(contentsOf: dir.appendingPathComponent(fileName))
        return key(fromJSON: data).map { (header, $0) }
    }

    /// The header for this plan: the key only on Max, nothing otherwise.
    static func header(plan: String?, key: (name: String, value: String)?) -> (name: String, value: String)? {
        Entitlements.allows(plan: plan, "byok") ? key : nil
    }

    /// What every call carries: the App Group's key, on Max.
    static func headerForCall() -> (name: String, value: String)? {
        guard let own = current() else { return nil }
        return header(plan: ServerPlan.current(deviceId: SettingsStore.current.deviceId), key: own)
    }

    private static var cached: (stamp: Date?, value: (name: String, value: String)?)?

    /// The App Group's byok.json, read again only when the file changes
    /// (every server call asks).
    static func current() -> (name: String, value: String)? {
        guard let dir = AppGroupStore.bridgeDir else { return nil }
        let path = dir.appendingPathComponent(fileName).path
        let stamp = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if let cached, cached.stamp == stamp { return cached.value }
        let value = stamp == nil ? nil : header(in: dir)
        cached = (stamp, value)
        return value
    }
}
