package com.arpit.glyf.ime

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Share Glyf (ShareGlyf): the words, the switch, and when the strip offers it. */
class ShareGlyfTest {

    @Test fun theMessage() {
        assertEquals("Try Glyf, the AI keyboard: https://www.tryglyf.com", ShareGlyf.MESSAGE)
        assertEquals("share", ShareGlyf.TOOL)
        assertEquals("Share Glyf", ShareGlyf.TITLE)
    }

    @Test fun theSwitchDefaultsOn() {
        assertTrue(ShareGlyf.isOn(JSONObject()))
        assertTrue(ShareGlyf.isOn(JSONObject().put("shareGlyf", true)))
        assertFalse(ShareGlyf.isOn(JSONObject().put("shareGlyf", false)))
    }

    @Test fun theMenuTileFollowsTheSwitch() {
        assertTrue(ToolIcon.TOOLS.any { it.first == ShareGlyf.TOOL && it.second == ShareGlyf.TITLE })
        assertTrue(CryptoApp.toolShown(ShareGlyf.TOOL, JSONObject()))
        assertFalse(CryptoApp.toolShown(ShareGlyf.TOOL, JSONObject().put("shareGlyf", false)))
        // The switch hides only Share Glyf.
        assertTrue(CryptoApp.toolShown("search", JSONObject().put("shareGlyf", false)))
        // A free tool: everyone can share.
        assertTrue(Entitlements.allows("free", ShareGlyf.TOOL))
    }

    @Test fun offeredRightAfterTheWord() {
        for (t in listOf("glyf ", "Glyf ", "GLYF ", "I use glyf ", "try glyf!", "try Glyf. ", "love glyf, ",
                "is it glyf?", "glyf\n", "(glyf) ", "hey\nglyf "))
            assertTrue(t, ShareGlyf.offered(t))
    }

    @Test fun notWhileTypingNorForOtherWords() {
        for (t in listOf("", "glyf", "gly", "glyfs ", "myglyf ", "unglyf ", "#glyf ", "@glyf ", "glyf.com",
                "tryglyf.com ", "glyf_x ", "glyf and ", "glyf  next", "glyph ", "the glyf keyboard "))
            assertFalse(t, ShareGlyf.offered(t))
    }
}
