import Foundation

/// Share Glyf (Arpit, 2026-12-13): a tile in the g menu that puts Glyf's
/// link in the chat, and a strip offer right after someone types "glyf".
/// The site for now; the App Store, Play and Seeker links once they're live.
/// People turn both off with `shareGlyf` in the app.
enum ShareGlyf {
    static let link = "https://www.tryglyf.com"
    static let message = "Try Glyf, the AI keyboard: \(link)"

    static var on: Bool { SettingsStore.current.shareGlyf != false }

    /// What to type: the message, after a space when the field already ends
    /// in a word.
    static func text(before: String) -> String {
        guard let last = before.last, !last.isWhitespace else { return message }
        return " " + message
    }

    /// The strip's offer, tapped right after "glyf": the link alone, so the
    /// sentence reads "try glyf https://www.tryglyf.com", never "glyf Try
    /// Glyf, …" (the menu's tile types the whole message).
    static func chipText(before: String) -> String {
        guard let last = before.last, !last.isWhitespace else { return link }
        return " " + link
    }

    /// Whether the strip should offer sharing: the word just finished
    /// (followed by a space or punctuation) is "glyf", any case. A link
    /// already typed in the field means it's been shared.
    static func offer(before: String, enabled: Bool = on) -> Bool {
        guard enabled, !before.contains("tryglyf.com") else { return false }
        let trimmed = before.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?;:"))
        guard trimmed.count < before.count else { return false }  // still typing the word
        let word = trimmed.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).last
        return word.map { $0.lowercased() == "glyf" } ?? false
    }
}
