package com.arpit.glyf.ime

import java.util.Locale

/**
 * Translate's languages, the way Gboard's card picks them (iOS twin:
 * TranslatePanel, 16 Dec): "Detect language ⇄ Hindi" across the top, each
 * side a tap away from a list (Detect language, Recent, All languages).
 * Settings keys match iOS: translateFrom (absent = detect), translateTo,
 * translateRecent (newest first, five at most).
 */
object TranslateLanguages {

    /** The list's "All languages", as iOS lists them. */
    val ALL = listOf(
        "Afrikaans", "Arabic", "Bengali", "Bulgarian", "Catalan", "Chinese (Simplified)",
        "Chinese (Traditional)", "Croatian", "Czech", "Danish", "Dutch", "English", "Estonian",
        "Filipino", "Finnish", "French", "German", "Greek", "Gujarati", "Hebrew", "Hindi",
        "Hungarian", "Indonesian", "Italian", "Japanese", "Kannada", "Korean", "Latvian",
        "Lithuanian", "Malay", "Malayalam", "Marathi", "Nepali", "Norwegian", "Persian", "Polish",
        "Portuguese", "Punjabi", "Romanian", "Russian", "Serbian", "Slovak", "Slovenian",
        "Spanish", "Swahili", "Swedish", "Tamil", "Telugu", "Thai", "Turkish", "Ukrainian",
        "Urdu", "Vietnamese",
    )

    const val DETECT = "Detect language"
    const val MAX_RECENT = 5

    /** What each side says and where translations go; [from] null = detect. */
    data class Choice(val from: String?, val to: String)

    /** A row of the list: its words, and the language it picks (null = detect). */
    data class Row(val title: String, val language: String?)
    data class Section(val title: String?, val rows: List<Row>)

    /** The list for one side: Detect language (from only), Recent (the
     *  picked ones, then the person's two), All languages. */
    fun sections(from: Boolean, recent: List<String>, pair: Pair<String, String>): List<Section> {
        val out = mutableListOf<Section>()
        if (from) out.add(Section(null, listOf(Row(DETECT, null))))
        val r = recent.toMutableList()
        for (l in listOf(pair.first, pair.second)) if (l !in r) r.add(l)
        out.add(Section("Recent", r.take(MAX_RECENT).map { Row(it, it) }))
        out.add(Section("All languages", ALL.map { Row(it, it) }))
        return out
    }

    /** [language] picked for one side. The two sides never match: the
     *  other gives way (to the other of the person's two, or detect). */
    fun picked(c: Choice, fromSide: Boolean, language: String?, pair: Pair<String, String>): Choice =
        if (fromSide) {
            val to = if (language != null && language == c.to) other(c.to, pair) else c.to
            Choice(language, to)
        } else if (language != null) {
            Choice(if (language == c.from) null else c.from, language)
        } else c

    /** ⇄: the source (as picked, else as detected) becomes the target. Null
     *  when detecting has found nothing yet. */
    fun swapped(c: Choice, detected: String?): Choice? {
        val source = c.from ?: detected ?: return null
        return Choice(c.to, source)
    }

    /** The recents after [language] was picked: it first, five at most. */
    fun remembered(recent: List<String>, language: String): List<String> =
        (listOf(language) + recent.filter { it != language }).take(MAX_RECENT)

    /** The from side's words: the picked language, "Hindi (auto)" once
     *  detected, else "Detect language". */
    fun fromTitle(c: Choice, detected: String?): String =
        c.from ?: detected?.let { "$it (auto)" } ?: DETECT

    /** The box's words while empty. */
    fun placeholder(c: Choice): String = c.from?.let { "Type in $it" } ?: "Type or paste text"

    private fun other(language: String, pair: Pair<String, String>) =
        if (language == pair.first) pair.second else pair.first
}

/**
 * The language voice typing hears (iOS twin: VoiceLanguage, 16 Dec, "the
 * speaking should work in Hindi and other languages"): the one picked on the
 * voice strip's language button (settings voiceLanguage, "hi-IN"), else the
 * phone's. The button steps through the phone's languages, English, Hindi.
 */
object VoiceLanguage {

    /** The picked language, else the phone's own. */
    fun current(picked: String?, phone: Locale = Locale.getDefault()): String =
        picked?.takeIf { it.isNotBlank() } ?: phone.toLanguageTag()

    /** What the button steps through, in order: the phone's languages, then
     *  English and Hindi, one region each. [supported] (when known) leaves
     *  out what the recognizer can't hear. */
    fun options(preferred: List<String>, supported: Set<String>? = null): List<String> {
        val known = supported ?: emptySet()
        val out = mutableListOf<String>()
        fun add(id: String) {
            val tag = id.replace('_', '-')
            // A bare "hi" takes the region the recognizer knows it by.
            val full = if (tag.contains('-')) tag
                else known.firstOrNull { it.startsWith("$tag-") } ?: defaultRegion(tag)
            if (known.isNotEmpty() && full !in known) return
            if (out.any { language(it) == language(full) }) return
            out.add(full)
        }
        preferred.forEach(::add)
        add("en-US"); add("hi-IN")
        return out
    }

    private fun defaultRegion(tag: String) = when (tag.lowercase()) {
        "en" -> "en-US"
        "hi" -> "hi-IN"
        else -> tag
    }

    fun language(id: String): String = id.split('-', '_').first().lowercase()

    /** The button's face: the language's two letters ("EN", "HI"). */
    fun short(id: String): String = language(id).uppercase()

    /** Its name, for TalkBack ("Hindi"). */
    fun name(id: String): String =
        Locale(language(id)).getDisplayLanguage(Locale.ENGLISH).ifEmpty { id }

    /** The language after [id] in [options]; null with none. */
    fun next(id: String, options: List<String>): String? {
        if (options.isEmpty()) return null
        val i = options.indexOfFirst { language(it) == language(id) }
        return options[(i + 1).mod(options.size)]
    }
}

/** Ask Glyf's quick asks (iOS GlyfBar.quickAsks, 16 Dec): one tap each, so
 *  the box is never a blank page. They run custom.prompt with vars.prompt. */
object QuickAsks {
    fun asks(hasText: Boolean): List<String> =
        if (hasText) listOf("Reply to this", "Fix grammar", "Make it shorter", "More friendly",
            "More formal", "Summarize")
        else listOf("Write a birthday wish", "Say sorry nicely", "Invite friends to dinner",
            "Ask for a day off")
}
