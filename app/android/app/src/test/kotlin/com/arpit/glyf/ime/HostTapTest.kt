package com.arpit.glyf.ime

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Tapping the chat's text box leaves Search; the keyboard's own paste of a
 *  result does not (16 Dec 2026). */
class HostTapTest {
    @Test fun aTapInTheFieldLeavesSearch() = assertTrue(HostTap.leavesSearch(3000))
    @Test fun theKeyboardsOwnPasteDoesNot() {
        assertFalse(HostTap.leavesSearch(40))
        assertFalse(HostTap.leavesSearch(HostTap.OWN_WRITE_MS))
    }
}

class SearchKeysTest {
    @Test fun returnRunsANewQueryAndClosesOtherwise() {
        assertTrue(SearchKeys.returnCloses("", null))
        assertFalse(SearchKeys.returnCloses("coffee", null))
        assertTrue(SearchKeys.returnCloses("coffee", "coffee"))
        assertFalse(SearchKeys.returnCloses("coffee near me", "coffee"))
    }
}
