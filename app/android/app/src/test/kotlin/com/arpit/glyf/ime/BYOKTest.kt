package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** Bring your own AI: the IME reads bridge/byok.json, which the app writes
 *  when the person connects their OpenRouter account, and sends the key as
 *  X-Glyf-OpenRouter-Key. BYOKTests.swift is iOS's twin. */
class BYOKTest {

    private val key = "sk-or-v1-" + "ab12".repeat(16)

    private fun dirWith(json: String?): File {
        val dir = Files.createTempDirectory("byok").toFile()
        if (json != null) File(dir, "byok.json").writeText(json)
        return dir
    }

    @Test fun keyFormat() {
        assertTrue(BackendClient.isOpenRouterKey(key))
        assertFalse(BackendClient.isOpenRouterKey("sk-ant-api03-abcdefghijkl"))
        assertFalse(BackendClient.isOpenRouterKey("sk-or-"))
        assertFalse(BackendClient.isOpenRouterKey(" $key"))
    }

    @Test fun readsTheAppsFile() {
        assertEquals("X-Glyf-OpenRouter-Key", BackendClient.BYOK_HEADER)
        assertEquals(key, BackendClient.byokKeyIn(dirWith("""{"provider":"openrouter","key":"$key"}""")))
    }

    @Test fun nothingWithoutAValidFile() {
        assertNull(BackendClient.byokKeyIn(null))
        assertNull(BackendClient.byokKeyIn(dirWith(null)))
        assertNull(BackendClient.byokKeyIn(dirWith("""{"provider":"openrouter","key":"sk-ant-api03-abcdefghijkl"}""")))
        assertNull(BackendClient.byokKeyIn(dirWith("""{"provider":"other","key":"$key"}""")))
        assertNull(BackendClient.byokKeyIn(dirWith("not json")))
        assertNull(BackendClient.byokKeyFromJson(null))
    }

    /** Any provider's own key (16 Dec 2026). */
    @Test fun otherProvidersKeys() {
        val anthropic = "sk-ant-api03-" + "b".repeat(40)
        val openai = "sk-proj-" + "c".repeat(48)
        val gemini = "AQ.Ab8RN6" + "e".repeat(44)
        assertEquals("openrouter", BackendClient.aiKeyProvider(key))
        assertEquals("anthropic", BackendClient.aiKeyProvider(anthropic))
        assertEquals("openai", BackendClient.aiKeyProvider(openai))
        assertEquals("gemini", BackendClient.aiKeyProvider("AIza" + "d".repeat(35)))
        assertEquals("gemini", BackendClient.aiKeyProvider(gemini))
        assertNull(BackendClient.aiKeyProvider("not-a-key"))
        assertEquals(anthropic, BackendClient.byokKeyIn(dirWith("""{"provider":"anthropic","key":"$anthropic"}""")))
        assertEquals(gemini, BackendClient.byokKeyIn(dirWith("""{"provider":"gemini","key":"$gemini"}""")))
        assertNull(BackendClient.byokKeyIn(dirWith("""{"provider":"openai","key":"$anthropic"}""")))
    }

    /** Max only (19 Dec 2026): the key goes out on Max and on no other plan. */
    @Test fun onlyMaxSendsTheKey() {
        assertEquals(key, BackendClient.byokFor("max", key))
        for (plan in listOf("plus", "free", null, "Max")) assertNull(plan, BackendClient.byokFor(plan, key))
        assertNull(BackendClient.byokFor("max", null))
    }
}
