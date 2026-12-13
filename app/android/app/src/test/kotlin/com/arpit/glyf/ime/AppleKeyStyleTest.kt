package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS 27's letter board scaled to Android widths (AppleKeyStyle). */
class AppleKeyStyleTest {

    private val e = 0.01f

    @Test fun at402ItIsApplesBoard() {
        val m = AppleKeyStyle.metrics(402f)
        assertEquals(1f, m.scale, e)
        assertEquals(6.5f, m.margin, e)
        assertEquals(6f, m.gap, e)
        assertEquals(33.5f, m.letterWidth, e)
        assertEquals(45.5f, m.sideWidth, e)
        assertEquals(43f, m.keyHeight, e)
        assertEquals(54f, m.rowPitch, e)
        assertEquals(8.3f, m.radius, e)
        assertEquals(25f, m.lowerSize, e)
        assertEquals(23f, m.upperSize, e)
        assertEquals(28f, m.baseline, e)
        assertEquals(402f, m.contentWidth, e)
        // 123 and emoji 43.33 (130px/3), return 93 (279px/3): the grid's
        // 1.25 and 2.5 columns land within half a point.
        assertEquals(AppleKeyStyle.BOTTOM_KEY_WIDTH, m.bottomKeyWidth, 0.1f)
        assertEquals(AppleKeyStyle.RETURN_WIDTH, m.returnWidth, 0.3f)
        assertEquals(m.bottomKeyWidth, m.width(1.25f), e)
        // Ten letters, nine gaps and two margins are the whole width.
        assertEquals(402f, 10 * m.letterWidth + 9 * m.gap + 2 * m.margin, e)
    }

    @Test fun everythingScalesWithTheWidth() {
        for (w in listOf(360f, 393f, 412f, 430f, 480f)) {
            val m = AppleKeyStyle.metrics(w)
            val s = w / 402f
            assertEquals("$w", s, m.scale, e)
            assertEquals("$w", 43f * s, m.keyHeight, e)
            assertEquals("$w", 54f * s, m.rowPitch, e)
            assertEquals("$w", 33.5f * s, m.letterWidth, e)
            assertEquals("$w", 45.5f * s, m.sideWidth, e)
            assertEquals("$w", 8.3f * s, m.radius, e)
            assertEquals("$w", 25f * s, m.lowerSize, e)
            // Apple's proportions hold: key aspect, side keys, row gap.
            assertEquals(33.5f / 43f, m.letterWidth / m.keyHeight, 0.001f)
            assertEquals(45.5f / 33.5f, m.sideWidth / m.letterWidth, 0.001f)
            assertEquals(w, m.contentWidth, e)
        }
    }

    @Test fun smallAndHugeScreensAreHeld() {
        val tiny = AppleKeyStyle.metrics(280f)
        assertEquals(AppleKeyStyle.MIN_SCALE, tiny.scale, e)
        assertTrue(tiny.letterWidth > 0f)
        assertEquals(280f, 10 * tiny.letterWidth + 9 * tiny.gap + 2 * tiny.margin, e)
        // A foldable or tablet: rows and letters stop at 1.2x, keys widen
        // until 1.6x their height, then the board is centred.
        for (w in listOf(600f, 700f, 840f, 1280f)) {
            val m = AppleKeyStyle.metrics(w)
            assertEquals("$w", AppleKeyStyle.MAX_SCALE, m.scale, e)
            assertEquals("$w", 30f, m.lowerSize, e)
            assertTrue("$w", m.letterWidth <= m.keyHeight * AppleKeyStyle.MAX_LETTER_ASPECT + e)
            assertTrue("$w", m.contentWidth <= w + e)
            assertEquals("$w", m.contentWidth, 10 * m.letterWidth + 9 * m.gap + 2 * m.margin, e)
        }
        assertTrue(AppleKeyStyle.metrics(1280f).contentWidth < 1280f)
    }

    @Test fun aShortScreenShortensTheRowsNotTheWidths() {
        val free = AppleKeyStyle.metrics(412f)
        val capped = AppleKeyStyle.metrics(412f, maxRowPitchDp = 46f)
        assertEquals(46f, capped.rowPitch, e)
        assertEquals(46f * 43f / 54f, capped.keyHeight, e)
        assertEquals(free.letterWidth, capped.letterWidth, e)
        assertEquals(free.margin, capped.margin, e)
        assertTrue(capped.lowerSize < free.lowerSize)
        assertTrue(capped.radius < free.radius)
    }

    @Test fun coloursAreApples() {
        assertEquals(0xFFE2E3E8.toInt(), AppleKeyStyle.board(false))
        assertEquals(0xFFFFFFFF.toInt(), AppleKeyStyle.key(false))
        assertEquals(0xFF000000.toInt(), AppleKeyStyle.ink(false))
        assertEquals(0xFF222223.toInt(), AppleKeyStyle.board(true))
        assertEquals(0xFF464646.toInt(), AppleKeyStyle.key(true))
        assertEquals(0xFF3C3C3C.toInt(), AppleKeyStyle.keyPressed(true))
        assertEquals(0xFFDBDBDB.toInt(), AppleKeyStyle.keyPressed(false))
        assertEquals(0xFFFFFFFF.toInt(), AppleKeyStyle.ink(true))
    }
}
