package com.arpit.glyf.ime

import org.json.JSONObject
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.util.Base64

/**
 * The plan as Glyf's server says it (Arpit, 15 Dec 2026: "It should always
 * consider the server as the truth"), the twin of iOS's ServerPlan in
 * Entitlements.swift. The keyboard asks GET /meter/:deviceId every time it
 * opens; that answer counts while the keyboard runs. Its ticket (the plan
 * signed by the server's PLAN_TICKET_KEY for this phone, good for three
 * days: server/src/lib/planTicket.ts) is kept for when the network isn't
 * there, and only a ticket the public key below checks out counts. The
 * `plan` in the settings file is never read for unlocking: anyone can write
 * "max" there. Nothing heard and no good ticket: free.
 */
object ServerPlan {
    /** The public half of the server's PLAN_TICKET_KEY (SPKI DER, base64). */
    const val PUBLIC_KEY = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEOb37T7Td6aqFN3mJIn4BsLr6FcKY/gQeGBcPnEIfzexCtEXmG63V6HRJoiPZh6bT6NTlO5u/jwcVZkmXfHvNpQ=="

    private val PLANS = setOf("free", "plus", "max")

    /** What the server said while this keyboard has been running. */
    @Volatile
    var live: String? = null
        private set

    /** The keyboard's own kept ticket (its private prefs; set by the IME). */
    var load: () -> String? = { null }
    var save: (String) -> Unit = {}

    /** The plan to go by: the live answer, else the newest good ticket of the
     *  keyboard's and the app's ([appTicket], settings `planTicket`), else free. */
    fun current(deviceId: String, appTicket: String?, nowMs: Long = System.currentTimeMillis()): String {
        live?.let { return it }
        return listOfNotNull(load(), appTicket)
            .mapNotNull { body(it, deviceId, nowMs) }
            .maxByOrNull { it.second }?.first ?: "free"
    }

    /** The meter's answer. True when the plan the keyboard goes by changed. */
    fun adopt(plan: String?, ticket: String?, deviceId: String, appTicket: String?,
              nowMs: Long = System.currentTimeMillis()): Boolean {
        val before = current(deviceId, appTicket, nowMs)
        if (plan != null && plan in PLANS) live = plan
        if (ticket != null && body(ticket, deviceId, nowMs) != null) save(ticket)
        return current(deviceId, appTicket, nowMs) != before
    }

    /** For tests: forget what was heard. */
    fun reset() {
        live = null
        load = { null }
        save = {}
    }

    /** The plan in a ticket signed by [key], for [deviceId], not run out. */
    fun plan(ticket: String, deviceId: String, nowMs: Long = System.currentTimeMillis(),
             key: String = PUBLIC_KEY): String? = body(ticket, deviceId, nowMs, key)?.first

    /** (plan, signed-at ms), or null for a ticket that doesn't check out. */
    private fun body(ticket: String, deviceId: String, nowMs: Long, key: String = PUBLIC_KEY): Pair<String, Long>? = try {
        val parts = ticket.split(".")
        if (parts.size != 2) null else {
            val url = Base64.getUrlDecoder()
            val pub = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(Base64.getDecoder().decode(key)))
            val ok = Signature.getInstance("SHA256withECDSA").run {
                initVerify(pub)
                update(parts[0].toByteArray(Charsets.US_ASCII))
                verify(url.decode(parts[1]))
            }
            val obj = if (ok) JSONObject(String(url.decode(parts[0]), Charsets.UTF_8)) else null
            val p = obj?.optString("p")
            if (obj == null || p !in PLANS || obj.optString("d") != deviceId || obj.optLong("exp") <= nowMs) null
            else p!! to obj.optLong("iat")
        }
    } catch (_: Exception) {
        null
    }
}
