package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Shorten link (LinkShortener, 2026-12-14): which links the strip offers,
 *  TinyURL's call, its answer, and the tile's place on the paid plan. */
class LinkShortenerTest {

    private val long = "https://example.com/articles/2026/12/a-very-long-path?id=42"

    @Test fun theWords() {
        assertEquals("shorten", LinkShortener.TOOL)
        assertEquals("Shorten link", LinkShortener.TITLE)
        assertEquals(36, LinkShortener.MIN_LENGTH)
    }

    @Test fun aLongLinkAtTheEnd() {
        assertEquals(long to "", LinkShortener.linkToShorten(long))
        assertEquals(long to "", LinkShortener.linkToShorten("look at $long"))
        assertEquals(long to " ", LinkShortener.linkToShorten("look at $long "))
        assertEquals(long to "", LinkShortener.linkToShorten("first line\n$long"))
        val http = "http://example.com/some/long/enough/path/here"
        assertEquals(http to "", LinkShortener.linkToShorten(http))
        assertEquals("HTTPS://EXAMPLE.COM/SOME/LONG/ENOUGH/PATH" to "",
            LinkShortener.linkToShorten("HTTPS://EXAMPLE.COM/SOME/LONG/ENOUGH/PATH"))
    }

    @Test fun punctuationAndOneSpaceStayBehind() {
        assertEquals(long to ".", LinkShortener.linkToShorten("see $long."))
        assertEquals(long to ". ", LinkShortener.linkToShorten("see $long. "))
        assertEquals(long to ")!", LinkShortener.linkToShorten("(see $long)!"))
        assertEquals(long to "\"", LinkShortener.linkToShorten("it said $long\""))
        assertEquals(long to ",;:?]}' ", LinkShortener.linkToShorten("$long,;:?]}' "))
    }

    @Test fun wwwLinks() {
        val www = "www.example.com/a/long/path/to/some/page"
        assertEquals(www to "", LinkShortener.linkToShorten("go to $www"))
        assertEquals(www to "! ", LinkShortener.linkToShorten("$www! "))
    }

    @Test fun notOffered() {
        assertNull(LinkShortener.linkToShorten(""))
        assertNull(LinkShortener.linkToShorten(" "))
        // Two spaces, or words after it: the link is no longer the last thing.
        assertNull(LinkShortener.linkToShorten("$long  "))
        assertNull(LinkShortener.linkToShorten("$long and more"))
        assertNull(LinkShortener.linkToShorten("$long\n"))
        // Short links aren't worth it (35 characters).
        val short = "https://example.com/abcdefghijklmno"
        assertEquals(35, short.length)
        assertNull(LinkShortener.linkToShorten(short))
        assertNotNull(LinkShortener.linkToShorten(short + "p"))
        // Already short.
        assertNull(LinkShortener.linkToShorten("https://tinyurl.com/abcdefghijklmnopqrstuvwxyz"))
        assertNull(LinkShortener.linkToShorten("http://tinyurl.com/abcdefghijklmnopqrstuvwxyz12"))
        // Not a link.
        assertNull(LinkShortener.linkToShorten("averyveryveryverylongwordthatisnotalinkatall"))
        assertNull(LinkShortener.linkToShorten("ftp://example.com/a/long/path/to/some/file.zip"))
        assertNull(LinkShortener.linkToShorten("example.com/a/long/path/to/some/page/here"))
        assertNull(LinkShortener.linkToShorten("someone@example-company-with-a-long-name.com"))
    }

    @Test fun aCopiedLink() {
        assertEquals(long, LinkShortener.copiedLink("  $long\n"))
        assertEquals("www.a.co", LinkShortener.copiedLink("www.a.co"))
        assertNull(LinkShortener.copiedLink(null))
        assertNull(LinkShortener.copiedLink(""))
        assertNull(LinkShortener.copiedLink("read $long"))
        assertNull(LinkShortener.copiedLink("hello"))
        assertNull(LinkShortener.copiedLink("https://tinyurl.com/abc123"))
    }

    @Test fun theRequest() {
        assertEquals("https://tinyurl.com/api-create.php?url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1%26c%3D2",
            LinkShortener.requestUrl("https://example.com/a?b=1&c=2"))
        // www. gets https:// before it is encoded.
        assertEquals("https://tinyurl.com/api-create.php?url=https%3A%2F%2Fwww.example.com%2Fx",
            LinkShortener.requestUrl("www.example.com/x"))
        assertEquals("https://tinyurl.com/api-create.php?url=https%3A%2F%2FWWW.example.com%2Fx",
            LinkShortener.requestUrl("WWW.example.com/x"))
        // A + or # of the link's own stays inside url=.
        assertEquals("https://tinyurl.com/api-create.php?url=https%3A%2F%2Fe.com%2Fq%3Fx%3Da%2Bb%23top",
            LinkShortener.requestUrl("https://e.com/q?x=a+b#top"))
    }

    @Test fun theAnswer() {
        assertEquals("https://tinyurl.com/2abc3de", LinkShortener.parse("https://tinyurl.com/2abc3de"))
        assertEquals("https://tinyurl.com/2abc3de", LinkShortener.parse("  https://tinyurl.com/2abc3de\n"))
        assertEquals("https://tinyurl.com/2abc3de", LinkShortener.parse("http://tinyurl.com/2abc3de"))
        assertNull(LinkShortener.parse(null))
        assertNull(LinkShortener.parse(""))
        assertNull(LinkShortener.parse("Error"))
        assertNull(LinkShortener.parse("https://tinyurl.com/"))
        assertNull(LinkShortener.parse("https://evil.com/https://tinyurl.com/x"))
        assertNull(LinkShortener.parse("https://tinyurl.com.evil.com/x"))
        assertNull(LinkShortener.parse("<html><body>https://tinyurl.com/x</body></html>"))
        assertNull(LinkShortener.parse("https://tinyurl.com/x and more"))
    }

    @Test fun theTileIsPaid() {
        assertTrue(ToolIcon.TOOLS.any { it.first == LinkShortener.TOOL && it.second == LinkShortener.TITLE })
        // Near the end of the menu, after Share Glyf.
        val ids = ToolIcon.TOOLS.map { it.first }
        assertTrue(ids.indexOf(LinkShortener.TOOL) > ids.indexOf(ShareGlyf.TOOL))
        assertTrue(LinkShortener.TOOL in Entitlements.PAID_TOOLS)
        assertFalse(LinkShortener.TOOL in Entitlements.FREE_TOOLS)
        assertFalse(Entitlements.allows("free", LinkShortener.TOOL))
        assertFalse(Entitlements.allows(null, LinkShortener.TOOL))
        assertTrue(Entitlements.allows("plus", LinkShortener.TOOL))
        assertTrue(Entitlements.allows("max", LinkShortener.TOOL))
        assertEquals("Shorten link is in Plus", Entitlements.paywallTitle(Entitlements.name(LinkShortener.TOOL)))
        assertTrue(CryptoApp.toolShown(LinkShortener.TOOL, org.json.JSONObject()))
    }

    /** Shorten link's box (16 Dec): what was typed or pasted, as a link. */
    @Test fun aTypedLinkInTheBox() {
        assertEquals("https://example.com/a?b=1", LinkShortener.typedLink(" https://example.com/a?b=1 "))
        assertEquals("www.example.com/page", LinkShortener.typedLink("www.example.com/page"))
        assertEquals("https://example.com/some/page", LinkShortener.typedLink("example.com/some/page"))
        assertEquals("https://glyf.so", LinkShortener.typedLink("glyf.so"))
        assertNull(LinkShortener.typedLink(""))
        assertNull(LinkShortener.typedLink("hello world"))
        assertNull(LinkShortener.typedLink("v1.2"))
        assertNull(LinkShortener.typedLink("not a link.com"))
    }
}
