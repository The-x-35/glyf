package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Translate's Gboard card, voice typing's language button and Ask Glyf's
 *  quick asks (iOS twins, 16 Dec). */
class ToolLanguagesTest {

    private val pair = "English" to "Hindi"

    @Test fun theListForEachSide() {
        val from = TranslateLanguages.sections(from = true, recent = listOf("Spanish"), pair = pair)
        assertEquals(listOf(null, "Recent", "All languages"), from.map { it.title })
        assertEquals(TranslateLanguages.Row("Detect language", null), from[0].rows.single())
        assertEquals(listOf("Spanish", "English", "Hindi"), from[1].rows.map { it.title })
        val to = TranslateLanguages.sections(from = false, recent = emptyList(), pair = pair)
        assertEquals(listOf("Recent", "All languages"), to.map { it.title })
        assertEquals(listOf("English", "Hindi"), to[0].rows.map { it.language })
        assertEquals(TranslateLanguages.ALL.size, to[1].rows.size)
        assertEquals("Afrikaans", to[1].rows.first().title)
    }

    @Test fun theSidesNeverMatch() {
        val c = TranslateLanguages.Choice(null, "Hindi")
        assertEquals(TranslateLanguages.Choice("Spanish", "Hindi"),
            TranslateLanguages.picked(c, fromSide = true, language = "Spanish", pair = pair))
        // From = the target: the target gives way to the other of the two.
        assertEquals(TranslateLanguages.Choice("Hindi", "English"),
            TranslateLanguages.picked(c, fromSide = true, language = "Hindi", pair = pair))
        // To = the source: the source goes back to detecting.
        assertEquals(TranslateLanguages.Choice(null, "Spanish"),
            TranslateLanguages.picked(TranslateLanguages.Choice("Spanish", "Hindi"), false, "Spanish", pair))
        assertEquals(TranslateLanguages.Choice(null, "Hindi"),
            TranslateLanguages.picked(TranslateLanguages.Choice("Spanish", "Hindi"), true, null, pair))
    }

    @Test fun swapTakesTheDetectedLanguage() {
        assertNull(TranslateLanguages.swapped(TranslateLanguages.Choice(null, "Hindi"), null))
        assertEquals(TranslateLanguages.Choice("Hindi", "English"),
            TranslateLanguages.swapped(TranslateLanguages.Choice(null, "Hindi"), "English"))
        assertEquals(TranslateLanguages.Choice("Hindi", "Spanish"),
            TranslateLanguages.swapped(TranslateLanguages.Choice("Spanish", "Hindi"), "English"))
    }

    @Test fun recentsAndWords() {
        assertEquals(listOf("Hindi", "Spanish"), TranslateLanguages.remembered(listOf("Spanish", "Hindi"), "Hindi"))
        assertEquals(5, TranslateLanguages.remembered(listOf("a", "b", "c", "d", "e"), "f").size)
        assertEquals("Detect language", TranslateLanguages.fromTitle(TranslateLanguages.Choice(null, "Hindi"), null))
        assertEquals("English (auto)", TranslateLanguages.fromTitle(TranslateLanguages.Choice(null, "Hindi"), "English"))
        assertEquals("Spanish", TranslateLanguages.fromTitle(TranslateLanguages.Choice("Spanish", "Hindi"), "English"))
        assertEquals("Type or paste text", TranslateLanguages.placeholder(TranslateLanguages.Choice(null, "Hindi")))
        assertEquals("Type in Spanish", TranslateLanguages.placeholder(TranslateLanguages.Choice("Spanish", "Hindi")))
    }

    @Test fun voiceOptionsAreThePhonesLanguagesThenEnglishAndHindi() {
        val known = setOf("en-US", "en-IN", "hi-IN", "es-ES", "fr-FR")
        assertEquals(listOf("en-IN", "hi-IN"), VoiceLanguage.options(listOf("en-IN", "hi"), known))
        assertEquals(listOf("es-ES", "en-US", "hi-IN"), VoiceLanguage.options(listOf("es-ES"), known))
        // A language the recognizer doesn't know is left out.
        assertEquals(listOf("fr-FR", "en-US", "hi-IN"), VoiceLanguage.options(listOf("xx-YY", "fr-FR"), known))
        // Android can't list what its recognizer knows up front: all are offered.
        assertEquals(listOf("en-GB", "hi-IN"), VoiceLanguage.options(listOf("en_GB", "en-US", "hi")))
        assertEquals(listOf("de-DE", "en-US", "hi-IN"), VoiceLanguage.options(listOf("de-DE")))
    }

    @Test fun oneTapStepsToTheNextLanguage() {
        val options = listOf("en-IN", "hi-IN")
        assertEquals("hi-IN", VoiceLanguage.next("en-IN", options))
        assertEquals("en-IN", VoiceLanguage.next("hi-IN", options))
        assertEquals("hi-IN", VoiceLanguage.next("en_GB", options))   // same language, other region
        assertEquals("en-IN", VoiceLanguage.next("fr-FR", options))   // not listed: the first
        assertNull(VoiceLanguage.next("en-IN", emptyList()))
    }

    @Test fun voiceButtonFaceAndName() {
        assertEquals("HI", VoiceLanguage.short("hi-IN"))
        assertEquals("EN", VoiceLanguage.short("en-US"))
        assertEquals("Hindi", VoiceLanguage.name("hi-IN"))
        assertEquals("hi-IN", VoiceLanguage.current("hi-IN"))
        assertEquals("en-GB", VoiceLanguage.current(null, java.util.Locale.UK))
        assertEquals("en-GB", VoiceLanguage.current("", java.util.Locale.UK))
    }

    @Test fun quickAsks() {
        assertEquals(listOf("Reply to this", "Fix grammar", "Make it shorter", "More friendly",
            "More formal", "Summarize"), QuickAsks.asks(hasText = true))
        assertEquals(listOf("Write a birthday wish", "Say sorry nicely", "Invite friends to dinner",
            "Ask for a day off"), QuickAsks.asks(hasText = false))
    }
}
