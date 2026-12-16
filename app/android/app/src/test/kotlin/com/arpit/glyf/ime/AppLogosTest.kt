package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Search's app marks (16 Dec, iOS AppLogosTests): Google's G in its four
 *  colours from its own path, YouTube's red; the path reader under them. */
class AppLogosTest {

    @Test fun everyAppHasAMark() {
        assertEquals(listOf("GOOGLE", "YOUTUBE", "SHORTS", "MAPS", "CONTACTS"), AppLogo.values().map { it.name })
    }

    @Test fun googleGHasItsFourColours() {
        assertEquals(listOf(0xEA4335, 0x4285F4, 0xFBBC05, 0x34A853), AppLogos.GOOGLE_PARTS.map { it.first })
        assertEquals(0xFF0000, AppLogos.YOUTUBE_RED)
        // Every part is one closed shape inside the 48-unit square, read by
        // the same path reader the trade marks use (SvgPath).
        for ((_, d) in AppLogos.GOOGLE_PARTS) {
            val ops = SvgPath.ops(d)
            assertEquals('M', ops.first().cmd)
            assertEquals('Z', ops.last().cmd)
            for (op in ops) if (op.v.isNotEmpty()) {
                val x = op.v[op.v.size - 2]; val y = op.v[op.v.size - 1]
                assertTrue("$x,$y", x in -0.01f..48.01f && y in -0.01f..48.01f)
            }
        }
        // The G's red top ends where it began.
        val red = SvgPath.ops(AppLogos.GOOGLE_PARTS[0].second)
        val end = red[red.size - 2].v
        assertEquals(24f, end[4], 0.001f); assertEquals(9.5f, end[5], 0.001f)
        // The yellow side's smooth curve ("s") reads as a cubic.
        assertTrue(SvgPath.ops(AppLogos.GOOGLE_PARTS[2].second).count { it.cmd == 'C' } >= 4)
    }
}
