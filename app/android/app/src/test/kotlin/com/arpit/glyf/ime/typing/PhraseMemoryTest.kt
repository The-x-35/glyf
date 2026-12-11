package com.arpit.glyf.ime.typing

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS GlyfEngineTests.testRepeatedSentencesAreOfferedBack, line for line. */
class PhraseMemoryTest {
    @Test fun repeatedSentencesAreOfferedBack() {
        val m = PhraseMemory()
        val day = 20_000
        assertNull(m.completion("on my ", day))
        // Sent once, offered from the next time (review, 2026-12-11).
        m.record("On my way, be there in 10!", day)
        assertEquals("way, be there in 10!", m.completion("On my ", day))
        m.record("on my way, be there in 10", day)
        assertEquals("way, be there in 10", m.completion("On my ", day))
        // The one sent most wins over the one sent last.
        m.record("On my way home now", day)
        assertEquals("be", m.nextWord("On my way ", day))
        repeat(2) { m.record("On my way home now", day) }
        assertEquals("home", m.nextWord("On my way ", day))
        val three = PhraseMemory()
        three.record("on my way", day)
        assertEquals("three words are a phrase", "way", three.nextWord("On my ", day))
        assertEquals("be there in 10", m.completion("ok. On my way, ", day))
        assertNull(m.completion("On my wa", day))
        assertNull(m.completion("On ", day))
        assertNull(m.completion("On my ", day + 61))
        // The strip offers it a word at a time, never as a phrase (D108).
        assertEquals("way", m.nextWord("On my ", day))
        assertEquals("10", m.nextWord("On my way, be there in ", day))
        assertNull(m.nextWord("On my wa", day))
        val n = PhraseMemory()
        repeat(3) {
            n.record("your code is 482913 for login", day)
            n.record("see https://tryglyf.com for more", day)
            n.record("ok cool", day)
        }
        assertTrue(n.entries.isEmpty())
        assertEquals("On my way, be there soon!", PhraseMemory.endedSentence("Hi. On my way, be there soon! "))
        assertNull(PhraseMemory.endedSentence("On my way"))
        assertEquals("Running late today", PhraseMemory.lastSentence("Hi! Running late today"))
        // Saved and read back.
        val back = PhraseMemory.fromJson(m.toJson())
        assertEquals("way home now", back.completion("On my ", day))
    }
}
