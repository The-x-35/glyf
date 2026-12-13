package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The `brandColor` setting (BrandColor): parsing, the default, and the
 *  tones every accent is drawn from. */
class BrandColorTest {

    private val white = 0xFFFFFFFF.toInt()
    private val black = 0xFF000000.toInt()

    @Test fun defaultIsGlyfPurple() {
        assertEquals(0xFF7C5CFF.toInt(), BrandColor.DEFAULT)
        assertEquals(BrandColor.DEFAULT, BrandColor.parse(null))
        assertEquals(BrandColor.DEFAULT, BrandColor.parse(""))
        assertEquals("#7C5CFF", BrandColor.hex(BrandColor.DEFAULT))
    }

    @Test fun parsesHex() {
        assertEquals(0xFF7C5CFF.toInt(), BrandColor.parse("#7C5CFF"))
        assertEquals(0xFF7C5CFF.toInt(), BrandColor.parse("#7c5cff"))
        assertEquals(0xFF34C759.toInt(), BrandColor.parse("34C759"))
        assertEquals(0xFFFF2D55.toInt(), BrandColor.parse("  #FF2D55 "))
        assertEquals(0xFF000000.toInt(), BrandColor.parse("#000000"))
        assertEquals("#FF2D55", BrandColor.hex(BrandColor.parse("#ff2d55")))
    }

    @Test fun anythingElseIsTheDefault() {
        for (bad in listOf("#7C5CF", "#7C5CFFAA", "#GGGGGG", "purple", "#", "rgb(1,2,3)", "#12345z"))
            assertEquals(bad, BrandColor.DEFAULT, BrandColor.parse(bad))
    }

    @Test fun wordsOnTheBrandAlwaysRead() {
        assertEquals(white, BrandColor.onBrand(BrandColor.DEFAULT))
        assertEquals(white, BrandColor.onBrand(BrandColor.parse("#007AFF")))
        assertEquals(black, BrandColor.onBrand(BrandColor.parse("#FFD60A")))
        assertEquals(black, BrandColor.onBrand(BrandColor.parse("#A0F0C0")))
        for (hex in listOf("#7C5CFF", "#FFD60A", "#FF2D55", "#34C759", "#111111", "#EEEEEE"))
            assertTrue(hex, BrandColor.contrast(BrandColor.onBrand(BrandColor.parse(hex)), BrandColor.parse(hex)) >= 3.0)
    }

    @Test fun chipWordsKeepTodaysPurple() {
        // Glyf purple keeps today's chip words (#8A6CFF light, #C3B4FF dark).
        fun near(a: Int, b: Int) = listOf(16, 8, 0).all { kotlin.math.abs(((a shr it) and 255) - ((b shr it) and 255)) <= 6 }
        assertTrue(near(0xFF8A6CFF.toInt(), BrandColor.chipWords(BrandColor.DEFAULT, false)) ||
            near(0xFF866AFF.toInt(), BrandColor.chipWords(BrandColor.DEFAULT, false)))
        assertTrue(near(0xFFC3B4FF.toInt(), BrandColor.chipWords(BrandColor.DEFAULT, true)))
        // A light brand on a light card goes darker, so its words read.
        val yellow = BrandColor.parse("#FFD60A")
        assertTrue(BrandColor.contrast(BrandColor.chipWords(yellow, false), white) >
            BrandColor.contrast(yellow, white))
    }

    @Test fun pressedIsDarkerAndMixIsExact() {
        assertTrue(BrandColor.luminance(BrandColor.pressed(BrandColor.DEFAULT)) < BrandColor.luminance(BrandColor.DEFAULT))
        assertEquals(white, BrandColor.mix(black, white, 1f))
        assertEquals(black, BrandColor.mix(black, white, 0f))
        assertEquals(0x80FFFFFF.toInt(), BrandColor.withAlpha(white, 128 / 255f))
    }
}
