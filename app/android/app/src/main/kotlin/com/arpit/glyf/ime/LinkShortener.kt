package com.arpit.glyf.ime

import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Shorten link (Arpit, 2026-12-14: "add link shortner feature to glyf
 * too"; TinyURL, Plus): a long link just typed or pasted is offered on the
 * strip and swapped for its tinyurl.com one; the g menu's tile does the
 * same, or shortens a copied link. TinyURL's free, keyless endpoint, called
 * from the phone, and no other. The iPhone's twin is LinkShortener.swift.
 * Pure but for [shorten], so LinkShortenerTest pins the rest.
 */
object LinkShortener {

    /** The g menu's tool id (features.json tools.paid). */
    const val TOOL = "shorten"
    const val TITLE = "Shorten link"

    /** A short link is about 28 characters; shorter links aren't worth it. */
    const val MIN_LENGTH = 36

    private const val ENDPOINT = "https://tinyurl.com/api-create.php?url="
    private const val SHORT = "https://tinyurl.com/"
    private const val SHORT_HTTP = "http://tinyurl.com/"
    private const val CLOSERS = ".,;:!?)]}'\""

    private fun isLink(lower: String) =
        lower.startsWith("http://") || lower.startsWith("https://") || lower.startsWith("www.")

    /** The link the text before the cursor ends on, and what follows it
     *  (closing punctuation, then at most one space), or null: an http(s)://
     *  or www. link of [MIN_LENGTH] or more that isn't a tinyurl.com one. */
    fun linkToShorten(before: String): Pair<String, String>? {
        var text = before
        var trailing = ""
        if (text.endsWith(" ")) { trailing = " "; text = text.dropLast(1) }
        if (text.isEmpty() || text.last().isWhitespace()) return null
        var link = text.substring(text.indexOfLast { it.isWhitespace() } + 1)
        while (link.isNotEmpty() && link.last() in CLOSERS) {
            trailing = link.last() + trailing
            link = link.dropLast(1)
        }
        val lower = link.lowercase()
        if (!isLink(lower) || link.length < MIN_LENGTH || "tinyurl.com/" in lower) return null
        return link to trailing
    }

    /** A copy that is one link (http(s):// or www.), for the menu's tile. */
    fun copiedLink(copy: String?): String? {
        val t = copy?.trim().orEmpty()
        if (t.isEmpty() || t.any { it.isWhitespace() }) return null
        val lower = t.lowercase()
        if (!isLink(lower) || "tinyurl.com/" in lower) return null
        return t
    }

    /** What was typed or pasted into Shorten link's box (iOS typedLink,
     *  16 Dec), as a link to shorten: a full link, or a bare domain with a
     *  path, given https. Null for words that aren't one. */
    fun typedLink(typed: String): String? {
        val t = typed.trim()
        if (t.isEmpty() || t.any { it.isWhitespace() }) return null
        copiedLink(t)?.let { return it }
        val lower = t.lowercase()
        if (lower.startsWith("http://") || lower.startsWith("https://")) return t
        val host = t.split('/', limit = 2).first()
        val tld = host.substringAfterLast('.', "")
        if (!host.contains('.') || tld.length < 2 || !tld.all { it.isLetter() }) return null
        return "https://$t"
    }

    /** TinyURL's call for [link] (a www. link gets https:// first), the
     *  whole link encoded so its own ? & = stay inside TinyURL's url=. */
    fun requestUrl(link: String): String {
        val full = if (link.lowercase().startsWith("www.")) "https://$link" else link
        return ENDPOINT + URLEncoder.encode(full, "UTF-8")
    }

    /** The short link in TinyURL's answer (plain text), upgraded to https,
     *  or null for anything else (an error, a page). */
    fun parse(body: String?): String? {
        val t = body?.trim().orEmpty()
        if (t.any { it.isWhitespace() }) return null
        return when {
            t.startsWith(SHORT) && t.length > SHORT.length -> t
            t.startsWith(SHORT_HTTP) && t.length > SHORT_HTTP.length -> SHORT + t.removePrefix(SHORT_HTTP)
            else -> null
        }
    }

    /** Asks TinyURL (blocking: call it off the main thread); the short
     *  link, or null (no network, a refusal, a page). */
    fun shorten(link: String): String? = try {
        val conn = (URL(requestUrl(link)).openConnection() as HttpURLConnection).apply {
            connectTimeout = 4000
            readTimeout = 4000
        }
        try {
            if (conn.responseCode == 200) parse(conn.inputStream.bufferedReader().use { it.readText() }) else null
        } finally { conn.disconnect() }
    } catch (_: Exception) {
        null
    }
}
