package com.arpit.glyf.ime

import java.util.Locale

/**
 * Pay with UPI (Arpit, 2026-12-13: Pay has UPI and crypto). NPCI's circular
 * OC 76A (2024) bars intent-based person-to-person payments, and GPay,
 * PhonePe and Paytm decline a upi://pay link to a personal UPI ID, so the
 * keyboard copies the ID first and then opens the app the person picked
 * with the link (which fills what an app still takes, and a merchant ID
 * pays outright). India only. Pure, so UpiLinkTest pins the link, the ID
 * check, a copied ID or link read back, and which installed apps show;
 * GlyfIME does the copying, the finding and the opening.
 */
object UpiLink {

    /** The best-known UPI apps, as (name, package): first among the apps
     *  found, in this order, and what a `upiApp` setting may name them by. */
    val APPS = listOf(
        "GPay" to "com.google.android.apps.nbu.paisa.user",
        "PhonePe" to "com.phonepe.app",
        "Paytm" to "net.one97.paytm",
    )

    /** The package behind a known app's name (any case), or null. */
    fun packageOf(app: String): String? = APPS.firstOrNull { it.first.equals(app.trim(), ignoreCase = true) }?.second

    /** An app on the phone that opens upi://pay links (Arpit, 2026-12-13:
     *  "user shud select upi app ... or we detect them, showing all is bad"). */
    data class App(val pkg: String, val label: String)

    /** The apps the panel shows, at most [max]: each package once, the one
     *  the `upiApp` setting names first ([preferred]: a package or a known
     *  app's name, "phonepe"), then GPay, PhonePe and Paytm, then the rest
     *  by name. Nothing installed: nothing shown. */
    fun shownApps(installed: List<App>, preferred: String? = null, max: Int = 4): List<App> {
        val unique = installed.filter { it.pkg.isNotBlank() }.distinctBy { it.pkg }
        val want = preferred?.trim()?.takeIf { it.isNotEmpty() }?.let { packageOf(it) ?: it }
        val known = APPS.map { it.second }
        val ordered = unique.sortedWith(compareBy<App>(
            { if (it.pkg == want) 0 else 1 },
            { known.indexOf(it.pkg).let { i -> if (i < 0) known.size else i } },
            { it.label.lowercase(Locale.ROOT) },
        ))
        return ordered.take(max.coerceAtLeast(0))
    }

    /** What a copied UPI ID or UPI link asks for: who, and what the link
     *  fills (name, amount as "250.00", note), "" where it says nothing. */
    data class Payment(val id: String, val name: String = "", val amount: String = "", val note: String = "")

    /** A copy that is a UPI ID ("mom@okaxis") or a UPI link
     *  ("upi://pay?pa=mom@okaxis&pn=Mom&am=250&tn=Dinner", what scanning a
     *  UPI QR and copying gives), as a [Payment]; anything else null. An
     *  email is not a UPI ID: a handle with a dot ("gmail.com") never
     *  passes [isValidId]. A link without a valid pa is not a payment. */
    fun parse(text: String): Payment? {
        val t = text.trim()
        if (t.isEmpty() || t.length > 2048) return null
        if (!t.startsWith("upi://pay", ignoreCase = true)) {
            return if (isValidId(t)) Payment(t) else null
        }
        val rest = t.substring("upi://pay".length)
        if (rest.isNotEmpty() && rest[0] != '?' && rest[0] != '/') return null
        val query = rest.substringAfter('?', "").substringBefore('#')
        val values = mutableMapOf<String, String>()
        for (pair in query.split('&')) {
            if (pair.isEmpty()) continue
            val key = decode(pair.substringBefore('=')).trim().lowercase(Locale.ROOT)
            val value = decode(pair.substringAfter('=', "")).trim()
            if (key.isNotEmpty() && key !in values) values[key] = value
        }
        val id = values["pa"].orEmpty()
        if (!isValidId(id)) return null
        val cu = values["cu"].orEmpty()
        val am = if (cu.isEmpty() || cu.equals("INR", ignoreCase = true)) amount(values["am"].orEmpty()).orEmpty() else ""
        return Payment(id, name = values["pn"].orEmpty().take(80), amount = am, note = values["tn"].orEmpty().take(80))
    }

    /** The chip's words for a copied payment: "mom@okaxis · ₹250". */
    fun chipText(p: Payment): String =
        if (p.amount.isEmpty()) p.id else "${p.id} · ${rupees(p.amount)}"

    /** "250.00" → "₹250", "1250.50" → "₹1,250.50", "125000" → "₹1,25,000"
     *  (Indian grouping: the last three digits, then twos). */
    fun rupees(amount: String): String {
        val whole = amount.substringBefore('.').trimStart('0').ifEmpty { "0" }
        val paise = amount.substringAfter('.', "").padEnd(2, '0').take(2)
        val grouped = if (whole.length <= 3) whole else {
            val head = whole.dropLast(3)
            head.reversed().chunked(2).joinToString(",").reversed() + "," + whole.takeLast(3)
        }
        return "₹" + grouped + if (paise == "00") "" else ".$paise"
    }

    /** Percent-decoding a link's value (UTF-8; "+" is a space, as the
     *  QR codes write it); a broken escape is kept as it was. */
    fun decode(s: String): String {
        val bytes = java.io.ByteArrayOutputStream()
        var i = 0
        while (i < s.length) {
            val c = s[i]
            if (c == '%' && i + 2 < s.length &&
                s[i + 1].digitToIntOrNull(16) != null && s[i + 2].digitToIntOrNull(16) != null) {
                bytes.write(s.substring(i + 1, i + 3).toInt(16))
                i += 3
            } else {
                val b = (if (c == '+') " " else c.toString()).toByteArray(Charsets.UTF_8)
                bytes.write(b, 0, b.size)
                i++
            }
        }
        return bytes.toString("UTF-8")
    }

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
