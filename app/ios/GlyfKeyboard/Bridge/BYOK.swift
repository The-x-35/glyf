import Foundation

/// Bring your own AI: when the person connected their own OpenRouter account
/// in the app (Profile › AI provider), the app writes bridge/byok.json
/// `{"provider": "openrouter", "key": "sk-or-…"}` and every call to Glyf's
/// server carries the key as X-Glyf-OpenRouter-Key, so the server answers
/// that phone's AI on their account (server lib/byok.ts). Android's twin is
/// BackendClient.byokKey.
enum BYOK {
    static let header = "X-Glyf-OpenRouter-Key"
    static let fileName = "byok.json"

    /// "sk-or-" and the key's own characters (the server's isOpenRouterKey).
    static func isOpenRouterKey(_ value: String) -> Bool {
        value.range(of: "^sk-or-[A-Za-z0-9._-]{8,256}$", options: .regularExpression) != nil
    }

    /// The key in byok.json's bytes, or nil for anything else.
    static func key(fromJSON data: Data?) -> String? {
        guard let data,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (obj["provider"] as? String) == "openrouter",
              let key = obj["key"] as? String, isOpenRouterKey(key) else { return nil }
        return key
    }

    /// The header to send, read from `dir`/byok.json; nil sends nothing.
    static func header(in dir: URL?) -> (name: String, value: String)? {
        guard let dir else { return nil }
        let data = try? Data(contentsOf: dir.appendingPathComponent(fileName))
        return key(fromJSON: data).map { (header, $0) }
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
