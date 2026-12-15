package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The review account's demo funds (2026-12-15): enough for a judge's Buy
 *  to reach the wallet's signature, and the balance says it's a demo. */
class DemoFundsTest {
    @Test fun demoFundsHoldSolAndUsdc() {
        val sol = PayPanelView.DEMO_FUNDS.first { it.mint == PayPanelView.WSOL }
        val usdc = PayPanelView.DEMO_FUNDS.first { it.mint == PayPanelView.USDC }
        assertEquals(1.0, sol.amount, 0.0)
        assertEquals(100.0, usdc.amount, 0.0)
        assertEquals(9, sol.decimals)
        assertEquals(6, usdc.decimals)
    }

    @Test fun theBalanceLineSaysDemo() {
        assertEquals("$100 USDC · ◎ 1 · demo", PayPanelView.balanceLine(100.0, 1.0, demo = true))
        assertTrue(!PayPanelView.balanceLine(12.4, 0.2, demo = false).contains("demo"))
    }
}
