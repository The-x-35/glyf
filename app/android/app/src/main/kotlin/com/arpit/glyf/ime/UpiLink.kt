package com.arpit.glyf.ime

import java.util.Locale

/**
 * Pay with UPI (Arpit, 2026-12-13: Pay has UPI and crypto). NPCI's circular
 * OC 76A (2024) bars intent-based person-to-person payments, and GPay,
 * PhonePe and Paytm decline a upi://pay link to a personal UPI ID, so the
 * keyboard copies the ID first and then opens the app the person picked
 * with the link (which fills what an app still takes, and a merchant ID
 * pays outright). India only. Pure, so UpiLinkTest pins the link and the
 * ID check; GlyfIME does the copying and the opening.
 */
object UpiLink {

    /** The apps the panel names, as (button, package). */
    val APPS = listOf(
        "GPay" to "com.google.android.apps.nbu.paisa.user",
        "PhonePe" to "com.phonepe.app",
        "Paytm" to "net.one97.paytm",
    )

    /** The package behind a button's name, or null ("Other app"). */
    fun packageOf(app: String): String? = APPS.firstOrNull { it.first == app }?.second

    private val ID = Regex("""^[A-Za-z0-9._-]{2,256}@[A-Za-z][A-Za-z0-9]{1,63}$""")

    /** A UPI ID in its simple form, name@handle ("arpit@okaxis",
     *  "98xxxxxx10@ybl"). Spaces around it are forgiven. */
    fun isValidId(id: String): Boolean = ID.matches(id.trim())

    /** UPI is offered where the person is in India: the region the app saved,
     *  else the phone's own country. */
    fun available(region: String?, localeCountry: String?): Boolean =
        (region?.takeIf { it.isNotBlank() } ?: localeCountry.orEmpty()).trim().uppercase(Locale.US) == "IN"

    /** "250" → "250.00"; blank, zero, negative or unreadable → null. */
    fun amount(text: String): String? {
        val v = text.trim().replace(",", "").toDoubleOrNull() ?: return null
        if (!v.isFinite() || v <= 0) return null
        return String.format(Locale.US, "%.2f", v)
    }

    /** The payee name: the one typed, else the ID's own name part
     *  ("mom@okaxis" → "mom"). NPCI's linking spec makes pn mandatory and
     *  apps refuse a link without it (UpiLink.swift's payeeName). */
    fun payeeName(name: String, id: String): String =
        name.trim().ifEmpty { id.trim().substringBefore('@') }

    /** upi://pay?pa=…&pn=…&am=…&cu=INR&tn=…, every value percent-encoded
     *  (UTF-8, spaces as %20, the ID's @ kept); pn always, an empty amount
     *  or note left out. */
    fun uri(id: String, name: String = "", amount: String = "", note: String = ""): String {
        val parts = mutableListOf("pa" to id.trim(), "pn" to payeeName(name, id))
        amount(amount)?.let { parts.add("am" to it) }
        parts.add("cu" to "INR")
        note.trim().takeIf { it.isNotEmpty() }?.let { parts.add("tn" to it) }
        return "upi://pay?" + parts.joinToString("&") { (k, v) -> "$k=${encode(v)}" }
    }

    /** RFC 3986's unreserved characters and @ as they are; the rest as %XX. */
    fun encode(s: String): String {
        val out = StringBuilder()
        for (b in s.toByteArray(Charsets.UTF_8)) {
            val c = b.toInt() and 0xFF
            val ch = c.toChar()
            if (c < 0x80 && (ch.isLetterOrDigit() || ch in "-._~@")) out.append(ch)
            else out.append('%').append(String.format(Locale.US, "%02X", c))
        }
        return out.toString()
    }
}
