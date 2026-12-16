package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The same steps as the iOS TourCoach tests: both keyboards coach alike. */
class TourCoachTest {
    private val home = Smart.Field("address", "Home", "12 Hill Road, Bandra")

    @Test fun mapsSearchLikeTheWebsite() {
        var s = TourCoach.State(step = "sakshi:0", text = "")
        assertEquals(TourCoach.Coach("search", "Search"), TourCoach.coach(s))
        s = s.copy(panel = TourCoach.Panel.Search("web", TourCoach.SearchView.Landing(0), ""))
        assertEquals(TourCoach.Coach("search:tab:maps", "Maps"), TourCoach.coach(s))
        s = s.copy(panel = TourCoach.Panel.Search("maps", TourCoach.SearchView.Typing, "coffee near me"))
        assertEquals(TourCoach.Coach("search:go", "Search"), TourCoach.coach(s))
        s = s.copy(panel = TourCoach.Panel.Search("maps", TourCoach.SearchView.Results(4), "coffee near me"))
        assertEquals(TourCoach.Coach("search:card:*", "Tap to share"), TourCoach.coach(s))
        assertNull(TourCoach.coach(s.copy(panel = TourCoach.Panel.None, text = "📍 Blue Tokai · Bandra")))
    }

    @Test fun throughTheMenuWhenTheToolIsOffTheStrip() {
        var s = TourCoach.State(step = "kabir:0", text = "", stripTools = emptySet())
        assertEquals(TourCoach.Coach("toolbar:glyf", "Tap g"), TourCoach.coach(s))
        s = s.copy(panel = TourCoach.Panel.Menu)
        assertEquals(TourCoach.Coach("shell:tile:search", "Search"), TourCoach.coach(s))
        // The menu leaves out what the strip shows: a tool there is tapped there.
        assertEquals(TourCoach.Coach("search", "Search"),
            TourCoach.coach(s.copy(stripTools = setOf("search"))))
        assertEquals(false, TourCoach.allowsChip("paste", "sakshi:0"))
        assertEquals(true, TourCoach.allowsChip("vault:wallet", "zoya:1"))
        assertEquals(false, TourCoach.allowsChip("paste", "semi:0"))
        assertEquals(true, TourCoach.allowsChip("paste", "semi:0", copied = true))
    }

    @Test fun vaultOpensOnWhicheverKeyHoldsIt() {
        var s = TourCoach.State(step = "mom:0", text = "",
            fields = listOf(Smart.Field("name", "Name", "Arpit"), home), vaultKey = "v")
        assertEquals(TourCoach.Coach("key:v", "Hold V"), TourCoach.coach(s))
        assertEquals(TourCoach.Coach("key:q", "Hold Q"), TourCoach.coach(s.copy(vaultKey = "q")))
        s = s.copy(panel = TourCoach.Panel.Vault)
        assertEquals(TourCoach.Coach("vault:card:1", "Tap Home"), TourCoach.coach(s))
        assertNull(TourCoach.coach(s.copy(panel = TourCoach.Panel.None, text = "12 Hill Road, Bandra")))
    }

    @Test fun rewriteMathAndTranslate() {
        val neha = TourCoach.State(step = "neha:0", text = "ya ill send it by 6 dont worry")
        assertEquals(TourCoach.Coach("key:space", "Hold glyf"), TourCoach.coach(neha))
        assertNull(TourCoach.coach(neha.copy(panel = TourCoach.Panel.Act(working = true, options = false))))
        assertEquals(TourCoach.Coach("act:option:work", "Professional"),
            TourCoach.coach(neha.copy(panel = TourCoach.Panel.Act(working = false, options = true))))

        assertEquals(TourCoach.Coach("strip:smart", "Tap"),
            TourCoach.coach(TourCoach.State(step = "zoya:0", text = "236/4", chip = "calc")))

        val sofia = TourCoach.State(step = "sofia:0", text = "", translateKey = "t")
        assertEquals(TourCoach.Coach("key:t", "Hold T"), TourCoach.coach(sofia))
        // Translate is Gboard's card: Spanish on the right first, then the
        // tour types into the box and the translation lands in the chat.
        val hindi = sofia.copy(panel = TourCoach.Panel.Translate(ready = false, target = "Hindi"))
        assertNull(TourCoach.autotype(hindi))
        assertEquals(TourCoach.Coach("translate:to", "Spanish"), TourCoach.coach(hindi))
        assertEquals(TourCoach.Coach("translate:lang:Spanish", "Spanish"),
            TourCoach.coach(sofia.copy(panel = TourCoach.Panel.TranslatePick)))
        val open = sofia.copy(panel = TourCoach.Panel.Translate(ready = false, target = "Spanish"))
        assertEquals("see you tomorrow", TourCoach.autotype(open))
        assertNull(TourCoach.coach(open))
        assertNull(TourCoach.coach(open.copy(text = "hasta mañana",
            panel = TourCoach.Panel.Translate(ready = true, target = "Spanish"))))
    }

    @Test fun investorChecksTheDayThenBooksIt() {
        var s = TourCoach.State(step = "investor:0", text = "", calendarKey = "c")
        // Hold c (the calendar's key), close the day, then the plan is typed.
        assertEquals(TourCoach.Coach("key:c", "Hold C"), TourCoach.coach(s))
        assertEquals(TourCoach.Coach("toolbar:glyf", "Tap g"), TourCoach.coach(s.copy(calendarKey = null)))
        assertNull(TourCoach.autotype(s))
        val day = s.copy(panel = TourCoach.Panel.Calendar(composing = false), calendarSeen = true)
        assertEquals(TourCoach.Coach("toolbar:glyf", "Close"), TourCoach.coach(day))
        s = s.copy(calendarSeen = true)
        assertEquals(TourCoach.INVESTOR_PLAN, TourCoach.autotype(s))
        assertNull(TourCoach.coach(s))
        assertNull(TourCoach.coach(s.copy(text = "investor me")))
        // Its chip becomes New Event, and Add puts it in the message.
        assertEquals(TourCoach.Coach("strip:smart", "Tap"),
            TourCoach.coach(s.copy(text = TourCoach.INVESTOR_PLAN, chip = "event")))
        assertEquals(TourCoach.Coach("event:add", "Add"), TourCoach.coach(
            s.copy(text = TourCoach.INVESTOR_PLAN, panel = TourCoach.Panel.Calendar(composing = true))))
        assertNull(TourCoach.coach(s.copy(text = "investor meet at 10pm 📅 Investor meet · Today, 10:00 – 11:00 PM")))
        assertEquals(TourCoach.Coach("key:delete", "Delete"), TourCoach.coach(s.copy(text = "hello")))
        assertEquals(true, TourCoach.allowsChip("event", "investor:0"))
        assertEquals(false, TourCoach.allowsChip("calc", "investor:0"))
    }
}
