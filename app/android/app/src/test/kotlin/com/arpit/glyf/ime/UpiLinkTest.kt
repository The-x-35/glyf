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
        assertEquals("com.phonepe.app", UpiLink.packageOf("phonepe"))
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

    // MARK: a copied UPI ID or link (Arpit, 2026-12-13: "copying qr or upi
    // id shud also show pay strip, like crypto address copying")

    @Test fun copiedIdIsAPayment() {
        assertEquals(UpiLink.Payment("mom@okaxis"), UpiLink.parse("mom@okaxis"))
        assertEquals(UpiLink.Payment("9876543210@ybl"), UpiLink.parse("  9876543210@ybl\n"))
    }

    @Test fun emailsAndWordsAreNot() {
        for (t in listOf("arpit@gmail.com", "me@example.co.in", "mail arpit@okaxis", "hello", "", "@ybl",
                         "https://pay.google.com", "upi://mandate?pa=mom@okaxis"))
            assertNull(t, UpiLink.parse(t))
    }

    @Test fun copiedQrLink() {
        assertEquals(UpiLink.Payment("mom@okaxis", "Mom", "250.00", "Dinner & cab"),
            UpiLink.parse("upi://pay?pa=mom@okaxis&pn=Mom&am=250&cu=INR&tn=Dinner%20%26%20cab"))
        // "+" is a space, as QR codes write names; keys in any case, extra keys ignored.
        assertEquals(UpiLink.Payment("shop.blr@icici", "Chai Point", "", ""),
            UpiLink.parse("UPI://PAY?PA=shop.blr%40icici&PN=Chai+Point&mc=5812&tr=T123"))
        // Our own link reads back the same.
        assertEquals(UpiLink.Payment("arpit@okaxis", "Arpit Singh", "250.00", "Dinner & cab"),
            UpiLink.parse(UpiLink.uri("arpit@okaxis", "Arpit Singh", "250", "Dinner & cab")))
    }

    @Test fun linkWithoutAValidPayeeIsNot() {
        assertNull(UpiLink.parse("upi://pay?pn=Mom&am=250"))
        assertNull(UpiLink.parse("upi://pay?pa=arpit@gmail.com&pn=x"))
        assertNull(UpiLink.parse("upi://payments?pa=mom@okaxis"))
    }

    @Test fun oddAmountsAreDropped() {
        assertEquals("", UpiLink.parse("upi://pay?pa=mom@okaxis&am=0")!!.amount)
        assertEquals("", UpiLink.parse("upi://pay?pa=mom@okaxis&am=abc")!!.amount)
        // Only rupees: an amount in another currency isn't filled in.
        assertEquals("", UpiLink.parse("upi://pay?pa=mom@okaxis&am=10&cu=USD")!!.amount)
        assertEquals("99.50", UpiLink.parse("upi://pay?pa=mom@okaxis&am=99.5")!!.amount)
    }

    @Test fun brokenEscapesAreKept() {
        assertEquals("100% sure", UpiLink.decode("100%25+sure"))
        assertEquals("50%", UpiLink.decode("50%"))
        assertEquals("a%zz", UpiLink.decode("a%zz"))
        assertEquals("café", UpiLink.decode("caf%C3%A9"))
    }

    @Test fun chipWords() {
        assertEquals("mom@okaxis", UpiLink.chipText(UpiLink.Payment("mom@okaxis")))
        assertEquals("mom@okaxis · ₹250", UpiLink.chipText(UpiLink.Payment("mom@okaxis", amount = "250.00")))
        assertEquals("₹1,250.50", UpiLink.rupees("1250.50"))
        assertEquals("₹1,25,000", UpiLink.rupees("125000.00"))
        assertEquals("₹0.50", UpiLink.rupees("0.50"))
        assertEquals("₹999", UpiLink.rupees("999.00"))
    }

    // MARK: which UPI apps the panel shows (Arpit, 2026-12-13: "user shud
    // select upi app ... or we detect them, showing all is bad")

    private val gpay = UpiLink.App("com.google.android.apps.nbu.paisa.user", "Google Pay")
    private val phonepe = UpiLink.App("com.phonepe.app", "PhonePe")
    private val paytm = UpiLink.App("net.one97.paytm", "Paytm")
    private val bhim = UpiLink.App("in.org.npci.upiapp", "BHIM")
    private val cred = UpiLink.App("com.dreamplug.androidapp", "CRED")
    private val amazon = UpiLink.App("in.amazon.mShop.android.shopping", "Amazon")

    @Test fun onlyInstalledAppsShow() {
        assertEquals(emptyList<UpiLink.App>(), UpiLink.shownApps(emptyList()))
        assertEquals(listOf(phonepe), UpiLink.shownApps(listOf(phonepe)))
    }

    @Test fun knownAppsFirstThenByName() {
        assertEquals(listOf(gpay, phonepe, bhim, cred),
            UpiLink.shownApps(listOf(cred, bhim, phonepe, gpay)))
        assertEquals(listOf(gpay, phonepe, paytm, amazon),
            UpiLink.shownApps(listOf(cred, amazon, bhim, paytm, phonepe, gpay)))
    }

    @Test fun eachAppOnce() {
        assertEquals(listOf(phonepe, bhim),
            UpiLink.shownApps(listOf(bhim, phonepe, phonepe.copy(label = "PhonePe Pay"), bhim)))
    }

    @Test fun theSettingsAppComesFirst() {
        val all = listOf(cred, bhim, paytm, phonepe, gpay)
        assertEquals(listOf(paytm, gpay, phonepe, bhim), UpiLink.shownApps(all, "net.one97.paytm"))
        assertEquals(listOf(phonepe, gpay, paytm, bhim), UpiLink.shownApps(all, "phonepe"))
        assertEquals(listOf(cred, gpay, phonepe, paytm), UpiLink.shownApps(all, "com.dreamplug.androidapp"))
        // Not on the phone, or nothing set: the usual order.
        assertEquals(listOf(gpay, phonepe, paytm, bhim), UpiLink.shownApps(all, "com.example.gone"))
        assertEquals(listOf(gpay, phonepe, paytm, bhim), UpiLink.shownApps(all, ""))
    }

    @Test fun atMostFour() {
        assertEquals(4, UpiLink.shownApps(listOf(cred, bhim, paytm, phonepe, gpay, amazon)).size)
        assertEquals(2, UpiLink.shownApps(listOf(cred, bhim, paytm), max = 2).size)
    }
}
