package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Pay with UPI: the link the apps are opened with and the UPI ID check
 *  (P2P links are declined since NPCI's OC 76A, so the ID is copied too). */
class UpiLinkTest {

    @Test fun validIds() {
        for (id in listOf("arpit@okaxis", "98765.43210@ybl", "a_b-c@paytm", " shop@upi ", "name@oksbi"))
            assertTrue(id, UpiLink.isValidId(id))
        for (id in listOf("", "arpit", "@okaxis", "arpit@", "a@b", "ar pit@ok", "arpit@ok axis", "a@@ok", "x@1bank"))
            assertFalse(id, UpiLink.isValidId(id))
    }

    @Test fun fullLink() {
        assertEquals("upi://pay?pa=arpit@okaxis&pn=Arpit%20Singh&am=250.00&cu=INR&tn=Dinner%20%26%20cab",
            UpiLink.uri("arpit@okaxis", "Arpit Singh", "250", "Dinner & cab"))
    }

    @Test fun emptyFieldsLeftOut() {
        assertEquals("upi://pay?pa=shop@upi&pn=shop&cu=INR", UpiLink.uri(" shop@upi ", "", "", " "))
        assertEquals("upi://pay?pa=shop@upi&pn=shop&am=0.50&cu=INR", UpiLink.uri("shop@upi", amount = ".5"))
    }

    @Test fun amounts() {
        assertEquals("1250.00", UpiLink.amount("1,250"))
        assertEquals("99.99", UpiLink.amount("99.99"))
        assertEquals("10.13", UpiLink.amount("10.125001"))
        assertNull(UpiLink.amount(""))
        assertNull(UpiLink.amount("0"))
        assertNull(UpiLink.amount("-5"))
        assertNull(UpiLink.amount("abc"))
    }

    @Test fun encoding() {
        assertEquals("caf%C3%A9%20%E2%82%B9", UpiLink.encode("café ₹"))
        assertEquals("a%2Bb%3Dc%3F", UpiLink.encode("a+b=c?"))
    }

    @Test fun indiaOnly() {
        assertTrue(UpiLink.available("IN", "US"))
        assertTrue(UpiLink.available("", "IN"))
        assertTrue(UpiLink.available(null, "in"))
        assertFalse(UpiLink.available("US", "IN"))
        assertFalse(UpiLink.available("", "GB"))
    }

    @Test fun apps() {
        assertEquals("com.google.android.apps.nbu.paisa.user", UpiLink.packageOf("GPay"))
        assertEquals("com.phonepe.app", UpiLink.packageOf("PhonePe"))
        assertEquals("net.one97.paytm", UpiLink.packageOf("Paytm"))
        assertNull(UpiLink.packageOf("Other app"))
    }

    /** NPCI's linking spec makes pn mandatory: with no name typed, the ID's
     *  name part goes (UpiLinkTests.testPayeeNameIsAlwaysSent on iOS). */
    @Test fun payeeNameIsAlwaysSent() {
        assertEquals("mom", UpiLink.payeeName("", "mom@okaxis"))
        assertEquals("9876543210", UpiLink.payeeName("  ", "9876543210@ybl"))
        assertEquals("Mom", UpiLink.payeeName(" Mom ", "mom@okaxis"))
        assertTrue(UpiLink.uri("mom@okaxis").contains("&pn=mom&"))
    }
}
