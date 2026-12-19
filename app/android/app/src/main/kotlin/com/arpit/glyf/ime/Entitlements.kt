package com.arpit.glyf.ime

/**
 * Free vs paid (Arpit, 2026-12-13: "move all features to paid features
 * now ... we need to be out with paid features asap on store"). Free keeps
 * typing (autocorrect, prediction, glide, emoji), the Calculator, the Vault
 * and 10 AI runs a week (the server counts those); Plus or Max unlocks the
 * rest. The lists are shared/plans/features.json's, which EntitlementsTest
 * checks them against, as the iPhone's Entitlements.swift is; an id that
 * is on neither list is paid, so a new tool is never free by accident.
 * Pure: the keyboard passes the plan the server gave it (ServerPlan), never
 * the settings file's `plan`.
 */
object Entitlements {

    /** Tools a free plan opens (features.json tools.free). */
    val FREE_TOOLS = listOf("calculator", "vault", "settings", "ask", "rewrite", "share", "clipboard")

    /** What else a free plan keeps (features.json features.free). */
    val FREE_FEATURES = listOf("typing", "autocorrect", "prediction", "glide", "emoji", "cashtags")

    /** Tools behind the paywall (features.json tools.paid), for reference:
     *  [allows] needs only the free lists. */
    val PAID_TOOLS = listOf("search", "style", "translate", "calendar", "tempmail", "gifs",
        "dictation", "glyfs", "pay", "games", "crypto", LinkShortener.TOOL)

    /** Features behind the paywall (features.json features.paid). */
    val PAID_FEATURES = listOf("stripChips", "aiSuggestions", "boundKeys", "themes",
        "translateBar", "voice")

    /** Max's alone (features.json "max"; Arpit, 19 Dec 2026: Plus $5 has
     *  every feature, Max $10 adds your own AI, Talk to us and early access). */
    val MAX_ONLY = listOf("byok", "talkToUs", "earlyAccess")

    /** AI runs a week on the free plan (the server enforces it). */
    const val FREE_RUNS_PER_WEEK = 10

    private val free = (FREE_TOOLS + FREE_FEATURES).toSet()

    /** A paid plan: everything. */
    fun isPaid(plan: String?): Boolean = plan == "plus" || plan == "max"

    /** Whether [plan] ("free", "plus", "max", or nothing yet) may use [id],
     *  a tool id (ToolIcon.TOOLS) or a feature id. The max list is Max's. */
    fun allows(plan: String?, id: String): Boolean =
        if (id in MAX_ONLY) plan == "max" else isPaid(plan) || id in free

    // MARK: the paywall's words (PaywallPanelView)

    /** "Translate is in Plus". */
    fun paywallTitle(name: String): String = "$name is in Plus"

    /** The tool a held key's glyf belongs to, for the plan check:
     *  "surface:vault" is the Vault, "connector:calendar" the Calendar, a
     *  skill (anything else) My glyfs. Entitlements.swift's bindingTool. */
    fun bindingTool(glyfId: String): String = when {
        glyfId == "surface:translate-hud" -> "translate"
        glyfId == "surface:tones" -> "rewrite"
        glyfId == "surface:notes" -> "vault"
        glyfId == "connector:meet" || glyfId == "connector:mockcal" -> "calendar"
        glyfId.startsWith("surface:") -> glyfId.removePrefix("surface:")
        glyfId.startsWith("connector:") -> glyfId.removePrefix("connector:")
        else -> "glyfs"
    }

    /** The one line under it: what free keeps. */
    const val PAYWALL_LINE = "Free has typing, Calculator, Vault and 10 AI runs a week"

    /** The app's route to its plans (glyf://open?path=paywall). */
    const val PAYWALL_PATH = "paywall"

    /** The name a locked thing goes by on the paywall: a tool by its menu
     *  title, a feature by the tool it belongs to. */
    fun name(id: String): String = when (id) {
        "voice" -> "Voice"
        "translateBar" -> "Translate"
        "boundKeys" -> "My glyfs"
        "stripChips", "aiSuggestions", "cashtags" -> "Smart strip"
        "themes" -> "Themes"
        else -> ToolIcon.TOOLS.firstOrNull { it.first == id }?.second ?: id
    }
}
