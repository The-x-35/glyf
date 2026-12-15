package com.arpit.glyf.ime

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The keyboard's plan is the server's (15 Dec 2026), never the settings
 *  file's. TICKET was signed by server/src/lib/planTicket.ts with a
 *  throwaway key whose public half is TEST_KEY: the format both sides speak. */
class ServerPlanTest {
    private val testKey = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEVcpuLz5lpr+fvSGSTg9oJeRtxIp1p9SMvRPqY9cQvSSCyiepaw5RbclYDepC+M4WJzyJnCYpgWUQeUw5b0hi6Q=="
    private val ticket = "eyJwIjoicGx1cyIsImQiOiJ0ZXN0LXBob25lIiwiaWF0IjoxODAwMDAwMDAwMDAwLCJleHAiOjE4MDAyNTkyMDAwMDB9.MEUCIQDdnl5QLY3TJMBx3sSn_XK5FHN9FOau17Fo8sXnPzX8_AIgYqsW1nJL2hiFXjMyqaVC3AKhxNyLv-lZR1Ho-YKwdHU"
    private val signedAt = 1_800_000_000_000L

    @After fun tearDown() = ServerPlan.reset()

    @Test fun readsTheServersTicket() {
        assertEquals("plus", ServerPlan.plan(ticket, "test-phone", signedAt + 1, testKey))
    }

    @Test fun onlyForItsPhone() {
        assertNull(ServerPlan.plan(ticket, "other-phone", signedAt + 1, testKey))
    }

    @Test fun runsOutAfterThreeDays() {
        assertNull(ServerPlan.plan(ticket, "test-phone", signedAt + 3L * 24 * 60 * 60 * 1000, testKey))
    }

    @Test fun aChangedPlanFailsTheSignature() {
        val (head, sig) = ticket.split(".")
        val body = String(java.util.Base64.getUrlDecoder().decode(head)).replace("\"plus\"", "\"max\"")
        val forged = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(body.toByteArray()) + "." + sig
        assertNull(ServerPlan.plan(forged, "test-phone", signedAt + 1, testKey))
        assertNull(ServerPlan.plan("max", "test-phone", signedAt + 1, testKey))
    }

    @Test fun anotherKeysTicketIsNotGlyfs() {
        // Signed by the throwaway key, so Glyf's own key refuses it.
        assertNull(ServerPlan.plan(ticket, "test-phone", signedAt + 1))
        assertEquals("free", ServerPlan.current("test-phone", ticket, signedAt + 1))
    }

    @Test fun nothingHeardIsFree() {
        assertEquals("free", ServerPlan.current("test-phone", null))
    }

    @Test fun theLiveAnswerCounts() {
        assertTrue(ServerPlan.adopt("max", null, "test-phone", null))
        assertEquals("max", ServerPlan.current("test-phone", null))
        assertTrue(Entitlements.allows(ServerPlan.current("test-phone", null), "search"))
        assertFalse(ServerPlan.adopt("max", null, "test-phone", null))
        assertTrue(ServerPlan.adopt("free", null, "test-phone", null))
        assertFalse(Entitlements.allows(ServerPlan.current("test-phone", null), "search"))
    }

    @Test fun aBadTicketIsNotKept() {
        var kept: String? = null
        ServerPlan.save = { kept = it }
        ServerPlan.adopt(null, "not.a-ticket", "test-phone", null)
        assertNull(kept)
    }
}
