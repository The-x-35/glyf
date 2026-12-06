package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The market card's figures (MarketPanelView), twin of MarketSurfaceTests on iOS. */
class MarketPanelTest {

    @Test fun changeIsFirstPointToLast() {
        assertEquals(10.0, MarketPanelView.change(listOf(1.0, 0.5, 1.1))!!, 1e-9)
        assertEquals(-50.0, MarketPanelView.change(listOf(2.0, 1.0))!!, 1e-9)
    }

    @Test fun noLineNoChange() {
        assertNull(MarketPanelView.change(emptyList()))
        assertNull(MarketPanelView.change(listOf(0.0, 1.0)))
    }

    @Test fun pillReadsSignedPercent() {
        assertEquals("+4.21%", MarketPanelView.pct(4.2134))
        assertEquals("-0.80%", MarketPanelView.pct(-0.8))
        assertEquals("+12.3%", MarketPanelView.pct(12.34))
        assertEquals("+0.00%", MarketPanelView.pct(0.0))
    }

    @Test fun rangesAreTheServersFour() {
        assertEquals(listOf("1h", "1d", "7d", "30d"), MarketPanelView.RANGES.map { it.first })
    }
}
