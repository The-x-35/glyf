package com.arpit.glyf.ime

/**
 * The brand colour (Arpit, 2026-12-13: "instead of blue etc use our purple
 * branding colour, we can change branding colour in settings"): the shared
 * setting `brandColor` ("#RRGGBB"), Glyf purple when it is missing or not a
 * colour. Every accent the keyboard draws (the primary return, bound-key
 * dots, the hold ring, highlights, chips' words, blue buttons) reads it
 * through Glass.accentPrimary. Pure ARGB maths, so BrandColorTest pins it.
 */
object BrandColor {

    /** Glyf purple, #7C5CFF. */
    const val DEFAULT = 0xFF7C5CFF.toInt()

    /** The setting's value, or [DEFAULT]: "#RRGGBB" (the # optional, any
     *  case, spaces trimmed). Anything else, alpha included, is ignored. */
    fun parse(hex: String?): Int {
        val s = hex?.trim()?.removePrefix("#") ?: return DEFAULT
        if (s.length != 6 || s.any { it !in '0'..'9' && it.lowercaseChar() !in 'a'..'f' }) return DEFAULT
        return (0xFF shl 24) or s.toInt(16)
    }

    /** "#RRGGBB" for [color]. */
    fun hex(color: Int): String = "#%06X".format(color and 0xFFFFFF)

    fun red(c: Int) = (c shr 16) and 0xFF
    fun green(c: Int) = (c shr 8) and 0xFF
    fun blue(c: Int) = c and 0xFF

    /** [a] moved [t] of the way to [b], opaque. */
    fun mix(a: Int, b: Int, t: Float): Int {
        val k = t.coerceIn(0f, 1f)
        fun ch(x: Int, y: Int) = Math.round(x + (y - x) * k)
        return (0xFF shl 24) or (ch(red(a), red(b)) shl 16) or (ch(green(a), green(b)) shl 8) or ch(blue(a), blue(b))
    }

    /** [c] at alpha [a] (0..1). */
    fun withAlpha(c: Int, a: Float): Int = (Math.round(a.coerceIn(0f, 1f) * 255) shl 24) or (c and 0xFFFFFF)

    /** Relative luminance (WCAG), 0 black .. 1 white. */
    fun luminance(c: Int): Double {
        fun f(v: Int): Double {
            val x = v / 255.0
            return if (x <= 0.04045) x / 12.92 else Math.pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * f(red(c)) + 0.7152 * f(green(c)) + 0.0722 * f(blue(c))
    }

    /** WCAG contrast between two colours. */
    fun contrast(a: Int, b: Int): Double {
        val x = luminance(a); val y = luminance(b)
        return (maxOf(x, y) + 0.05) / (minOf(x, y) + 0.05)
    }

    /** What reads on a key or button filled with [brand]: white, as on
     *  Apple's blue key, unless the brand is so light (a yellow, a mint)
     *  that white falls under 3:1, then black. */
    fun onBrand(brand: Int): Int =
        if (contrast(brand, 0xFFFFFFFF.toInt()) >= 3.0) 0xFFFFFFFF.toInt() else 0xFF000000.toInt()

    /** The brand pressed: 18% toward black, as Apple darkens its blue key. */
    fun pressed(brand: Int): Int = mix(brand, 0xFF000000.toInt(), 0.18f)

    /** The brand as words on a strip chip: lifted toward white so it reads
     *  on the chip's card (Glyf purple gives today's #8A6CFF light and
     *  #C3B4FF dark), or toward black for a light brand on a light card. */
    fun chipWords(brand: Int, dark: Boolean): Int = when {
        dark -> mix(brand, 0xFFFFFFFF.toInt(), 0.55f)
        luminance(brand) > 0.45 -> mix(brand, 0xFF000000.toInt(), 0.45f)
        else -> mix(brand, 0xFFFFFFFF.toInt(), 0.08f)
    }
}
