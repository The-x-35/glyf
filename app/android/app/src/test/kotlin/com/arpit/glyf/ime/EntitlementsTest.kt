package com.arpit.glyf.ime

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Free vs paid (Arpit, 2026-12-13): shared/plans/features.json's cases,
 *  and the keyboard's own lists equal to the file's, so the app, the
 *  iPhone keyboard (KeyboardEntitlementTests) and this one agree. */
class EntitlementsTest {

    private val plans: JSONObject by lazy {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null && !File(dir, "shared/plans/features.json").exists()) dir = dir.parentFile
        val file = File(requireNotNull(dir) { "shared/plans not found above ${System.getProperty("user.dir")}" },
            "shared/plans/features.json")
        JSONObject(file.readText())
    }

    private fun JSONArray.strings(): List<String> = (0 until length()).map { getString(it) }

    @Test fun everyCaseInTheFile() {
        val cases = plans.getJSONArray("cases")
        assertTrue(cases.length() > 0)
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val plan = if (c.isNull("plan")) null else c.getString("plan")
            val id = c.getString("id")
            assertEquals("$plan / $id", c.getBoolean("allowed"), Entitlements.allows(plan, id))
        }
    }

    @Test fun listsMatchTheFile() {
        val tools = plans.getJSONObject("tools")
        val features = plans.getJSONObject("features")
        assertEquals(tools.getJSONArray("free").strings(), Entitlements.FREE_TOOLS)
        assertEquals(tools.getJSONArray("paid").strings(), Entitlements.PAID_TOOLS)
        assertEquals(features.getJSONArray("free").strings(), Entitlements.FREE_FEATURES)
        assertEquals(features.getJSONArray("paid").strings(), Entitlements.PAID_FEATURES)
        assertEquals(plans.getInt("freeRunsPerWeek"), Entitlements.FREE_RUNS_PER_WEEK)
        assertEquals(plans.getJSONArray("max").strings(), Entitlements.MAX_ONLY)
    }

    /** Max's own list (19 Dec 2026): your own AI, Talk to us, early access. */
    @Test fun maxListIsMaxsAlone() {
        for (id in Entitlements.MAX_ONLY) {
            assertTrue(id, Entitlements.allows("max", id))
            assertFalse(id, Entitlements.allows("plus", id))
            assertFalse(id, Entitlements.allows("free", id))
            assertFalse(id, Entitlements.allows(null, id))
        }
    }

    @Test fun paidPlansOpenEverythingFreeOnlyItsList() {
        for (id in Entitlements.PAID_TOOLS + Entitlements.PAID_FEATURES) {
            assertTrue(id, Entitlements.allows("plus", id))
            assertTrue(id, Entitlements.allows("max", id))
            assertFalse(id, Entitlements.allows("free", id))
            assertFalse(id, Entitlements.allows(null, id))
            assertFalse(id, Entitlements.allows("", id))
            assertFalse(id, Entitlements.allows("Plus", id))
        }
        for (id in Entitlements.FREE_TOOLS + Entitlements.FREE_FEATURES) assertTrue(id, Entitlements.allows("free", id))
    }

    /** Every tool the keyboard offers is on one of the lists. */
    @Test fun everyToolIsListed() {
        val listed = (Entitlements.FREE_TOOLS + Entitlements.PAID_TOOLS).toSet()
        for ((id, _) in ToolIcon.TOOLS) assertTrue(id, id in listed)
    }

    /** The ids GlyfIME gates the strip, the keys and the bars with are on
     *  the paid list (a typo would lock or open the wrong thing). */
    @Test fun keyboardGatesArePaidFeatures() {
        for (id in listOf("stripChips", "aiSuggestions", "boundKeys", "voice", "translateBar"))
            assertTrue(id, id in Entitlements.PAID_FEATURES)
        assertTrue("tempmail" in Entitlements.PAID_TOOLS)
    }

    /** A cashtag's price and its CoinGecko chart are free (2026-12-15);
     *  Buy and Sell under it stay Plus with the rest of Pay. */
    @Test fun cashtagsAreFreePayIsNot() {
        assertTrue(Entitlements.allows("free", "cashtags"))
        assertTrue("cashtags" in Entitlements.FREE_FEATURES)
        assertFalse(Entitlements.allows("free", "pay"))
    }

    @Test fun paywallWords() {
        assertEquals("Translate is in Plus", Entitlements.paywallTitle(Entitlements.name("translate")))
        assertEquals("Voice is in Plus", Entitlements.paywallTitle(Entitlements.name("voice")))
        assertEquals("Translate", Entitlements.name("translateBar"))
        assertEquals("Crypto", Entitlements.name("crypto"))
        assertEquals("Free has typing, Calculator, Vault and 10 AI runs a week", Entitlements.PAYWALL_LINE)
    }

    /** A held key on free: the Vault opens; Calendar, Translate or a skill
     *  show the Plus card (13 Dec: "set keys not working"). */
    @Test fun heldKeysGoToTheirTool() {
        assertEquals("vault", Entitlements.bindingTool("surface:vault"))
        assertEquals("vault", Entitlements.bindingTool("surface:notes"))
        assertEquals("calendar", Entitlements.bindingTool("connector:calendar"))
        assertEquals("calendar", Entitlements.bindingTool("connector:meet"))
        assertEquals("translate", Entitlements.bindingTool("surface:translate-hud"))
        assertEquals("glyfs", Entitlements.bindingTool("skill-123"))
        assertTrue(Entitlements.allows("free", Entitlements.bindingTool("surface:vault")))
        assertFalse(Entitlements.allows("free", Entitlements.bindingTool("connector:calendar")))
    }
}
