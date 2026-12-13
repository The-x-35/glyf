package com.arpit.glyf.ime

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Crypto app (2026-12-13): every crypto tool in one place, and its
 *  Home switch hiding only the app. */
class CryptoAppTest {

    @Test fun rowsInOrder() {
        assertEquals(listOf("Uniswap", "Definitive", "NEAR Intents", "Send crypto", "Buy"), CryptoApp.rows.map { it.title })
        assertEquals(listOf("uniswap", "definitive", "near", "send", "buy"), CryptoApp.rows.map { it.id })
        // Every sponsor the menu's top row had is here.
        assertEquals(SponsorMenu.sponsors,
            CryptoApp.rows.filterIsInstance<CryptoApp.Row.Sponsor>().map { it.sponsor })
    }

    @Test fun switchHidesOnlyTheApp() {
        val off = JSONObject().put("cryptoApp", false)
        val on = JSONObject().put("cryptoApp", true)
        val missing = JSONObject()
        assertFalse(CryptoApp.toolShown("crypto", off))
        assertTrue(CryptoApp.toolShown("crypto", on))
        assertTrue(CryptoApp.toolShown("crypto", missing))
        assertTrue(CryptoApp.isOn(missing))
        for ((id, _) in ToolIcon.TOOLS.filter { it.first != "crypto" }) assertTrue(id, CryptoApp.toolShown(id, off))
    }

    @Test fun toolsListHasTheNewApps() {
        val ids = ToolIcon.TOOLS.map { it.first }
        assertTrue("calculator" in ids)
        assertTrue("crypto" in ids)
        assertEquals("Calculator", ToolIcon.TOOLS.first { it.first == "calculator" }.second)
        assertEquals("Crypto", ToolIcon.TOOLS.first { it.first == "crypto" }.second)
        assertTrue(Entitlements.allows("free", "calculator"))
        assertFalse(Entitlements.allows("free", "crypto"))
    }
}
