package com.arpit.glyf.ime

import org.json.JSONObject

/**
 * "Share Glyf" (Arpit, 2026-12-13): a tile in the g menu and a strip chip
 * when the person has just typed the word "glyf", both opening the phone's
 * share sheet with [MESSAGE]. The setting `shareGlyf` (missing = on) hides
 * both. Pure, so ShareGlyfTest pins when it is offered and what it says.
 */
object ShareGlyf {

    /** The g menu's tool id (features.json tools.free, the iPhone's too). */
    const val TOOL = "share"
    const val TITLE = "Share Glyf"
    const val MESSAGE = "Try Glyf, the AI keyboard: https://www.tryglyf.com"

    /** Whether the tile and the chip show; missing means on. */
    fun isOn(settings: JSONObject): Boolean = settings.optBoolean("shareGlyf", true)

    /** The word just typed, as a whole word: "glyf" in any case, finished
     *  by a space or a mark and nothing typed after it but those (at most
     *  one word-break's worth, so the offer goes once the next word starts).
     *  "glyfs", "myglyf", "glyf.com" and a "glyf" still being typed don't. */
    private val JUST_TYPED = Regex("""(?:^|[^\p{L}\p{N}_@#$./:-])glyf[ \t]?[.,!?;:)]?[ \t\n]?$""",
        RegexOption.IGNORE_CASE)

    /** True when the text before the cursor ends with "glyf" just typed as
     *  a whole word, then a space or a mark ("I use Glyf ", "try glyf!"). */
    fun offered(before: String): Boolean {
        if (before.isEmpty()) return false
        val last = before.last()
        // Still typing the word: no offer until it is finished.
        if (last.isLetterOrDigit()) return false
        return JUST_TYPED.containsMatchIn(before.takeLast(24))
    }
}
