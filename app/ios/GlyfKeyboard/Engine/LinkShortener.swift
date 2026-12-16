import Foundation

/// Shorten link (Arpit, 2026-12-14: "add link shortner feature to glyf
/// too"; TinyURL, Plus): a long link just typed or pasted is offered on the
/// strip and swapped for its tinyurl.com one; the g menu's tile does the
/// same, or shortens a copied link. TinyURL's free, keyless endpoint, called
/// from the phone. LinkShortener.kt is Android's twin.
enum LinkShortener {
    static let toolID = "shorten"
    static let title = "Shorten link"
    /// A short link is about 28 characters; shorter links aren't worth it.
    static let minLength = 36

    /// The link the text before the cursor ends on, and what follows it
    /// (closing punctuation, one space), or nil.
    static func linkToShorten(before: String) -> (link: String, trailing: String)? {
        var text = Substring(before)
        var trailing = ""
        if text.last == " " { trailing = " "; text = text.dropLast() }
        guard let token = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).last,
              token.endIndex == text.endIndex else { return nil }
        var link = String(token)
        while let last = link.last, ".,;:!?)]}'\"".contains(last) {
            trailing = String(last) + trailing
            link.removeLast()
        }
        let lower = link.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www."),
              link.count >= minLength,
              !lower.contains("tinyurl.com/") else { return nil }
        return (link, trailing)
    }

    /// A copy that is one link, for the menu's tile.
    static func copiedLink(_ copy: String?) -> String? {
        guard let t = copy?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
              !t.contains(where: \.isWhitespace) else { return nil }
        let lower = t.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") else { return nil }
        return t
    }

    /// TinyURL's call for `link` (a www. link gets https:// first).
    static func requestURL(for link: String) -> URL? {
        let full = link.lowercased().hasPrefix("www.") ? "https://" + link : link
        // The whole link encoded (all but A-Z a-z 0-9 - . _ ~): left as is,
        // its own ? & = + leak into TinyURL's query and the short link sends
        // people to "?id%3D123" instead of "?id=123".
        var unreserved = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127)))
        unreserved.insert(charactersIn: "-._~")
        guard let value = full.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return URL(string: "https://tinyurl.com/api-create.php?url=" + value)
    }

    /// The short link in TinyURL's answer, or nil for anything else.
    static func parse(_ body: String) -> String? {
        let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("https://tinyurl.com/"), !t.contains(where: \.isWhitespace) { return t }
        if t.hasPrefix("http://tinyurl.com/"), !t.contains(where: \.isWhitespace) {
            return "https://" + t.dropFirst("http://".count)
        }
        return nil
    }

    /// Asks TinyURL; the short link, or nil (no network, a refusal, a page).
    /// What was typed or pasted into Shorten link's box, as a link to
    /// shorten: a full link, or a bare domain with a path, given https.
    static func typedLink(_ typed: String) -> String? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return nil }
        if let l = copiedLink(t) { return l }
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return t }
        let host = t.split(separator: "/", maxSplits: 1).first.map(String.init) ?? t
        guard host.contains("."), let tld = host.split(separator: ".").last,
              tld.count >= 2, tld.allSatisfy(\.isLetter) else { return nil }
        return "https://" + t
    }

    static func shorten(_ link: String, completion: @escaping (String?) -> Void) {
        guard let url = requestURL(for: link) else { return completion(nil) }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        URLSession.shared.dataTask(with: req) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let short = ok ? data.flatMap { String(data: $0, encoding: .utf8) }.flatMap(parse) : nil
            DispatchQueue.main.async { completion(short) }
        }.resume()
    }
}
