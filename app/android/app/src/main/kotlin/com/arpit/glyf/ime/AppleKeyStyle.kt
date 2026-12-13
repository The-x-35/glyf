package com.arpit.glyf.ime

import kotlin.math.min

/**
 * iOS 27's letter board on Android (Arpit, 2026-12-13: "for androids we
 * will use apple's too as its clean design, make sure it looks good on all
 * diff sizes of androids"). Apple's numbers at a 402pt-wide iPhone, scaled
 * by the screen's width over 402, and the colours, all in one place so the
 * iOS side's measurements can be dropped in here later. Pure (no android.*),
 * so AppleKeyStyleTest pins it.
 */
object AppleKeyStyle {

    // MARK: geometry at 402 wide (points on iOS, dp here)

    const val REFERENCE_WIDTH = 402f
    /** Air left and right of the outer keys. */
    const val MARGIN = 6.5f
    /** Air between two keys in a row. */
    const val GAP = 6f
    const val KEY_HEIGHT = 43f
    /** Top of one row to the top of the next (11 between keys). */
    const val ROW_PITCH = 54f
    /** A letter key at 402: (402 - 13 - 54) / 10. */
    const val LETTER_WIDTH = 33.5f
    /** Shift and delete at 402. */
    const val SIDE_WIDTH = 45.5f
    /** Shift and delete against a letter key. */
    const val SIDE_RATIO = SIDE_WIDTH / LETTER_WIDTH
    /** 123 and the emoji key at 402 (130px at 3x). */
    const val BOTTOM_KEY_WIDTH = 130f / 3f
    /** Return at 402 (279px at 3x). */
    const val RETURN_WIDTH = 279f / 3f
    const val RADIUS = 8.3f
    /** Lowercase and capital letters, regular weight. */
    const val LOWER_SIZE = 25f
    const val UPPER_SIZE = 23f
    /** A letter's baseline, as a share of the key's height from its top. */
    const val BASELINE = 28f / 43f
    /** The press balloon's letter against the key's. */
    const val CALLOUT_LETTER = 1.5f

    /** Below 322 dp nothing shrinks further; past about 482 dp nothing
     *  grows further (the keys then widen, up to [MAX_LETTER_ASPECT]). */
    const val MIN_SCALE = 0.8f
    const val MAX_SCALE = 1.2f
    /** On a wide screen a letter key is at most this many times as wide as
     *  it is tall; the board is centred past that, so letters never balloon. */
    const val MAX_LETTER_ASPECT = 1.6f

    /** Everything a letter board needs for one screen width, in dp. */
    data class Metrics(
        /** The width scale (screen / 402, held between the bounds). */
        val scale: Float,
        /** The height scale: [scale], or less when a short screen caps the rows. */
        val vScale: Float,
        val margin: Float,
        val gap: Float,
        val keyHeight: Float,
        val rowPitch: Float,
        val letterWidth: Float,
        val sideWidth: Float,
        val bottomKeyWidth: Float,
        val returnWidth: Float,
        val radius: Float,
        val lowerSize: Float,
        val upperSize: Float,
        /** How wide the board's keys reach, margins included; the screen's
         *  width unless the key cap left air either side. */
        val contentWidth: Float,
    ) {
        /** Letter centre to letter centre across a row. */
        val pitch get() = letterWidth + gap
        /** A letter's baseline below its key's top. */
        val baseline get() = keyHeight * BASELINE
        /** A key [units] columns wide (the layout's units: 1.25 for 123 and
         *  emoji, 2.5 for return), the way the grid places it. */
        fun width(units: Float) = units * pitch - gap
    }

    /** Width scale for a screen [widthDp] wide. */
    fun scale(widthDp: Float): Float = (widthDp / REFERENCE_WIDTH).coerceIn(MIN_SCALE, MAX_SCALE)

    /** The board for a screen [widthDp] wide. [maxRowPitchDp] caps the rows
     *  on a short screen; the keys then shorten and the letters with them,
     *  while the widths still follow the screen. */
    fun metrics(widthDp: Float, maxRowPitchDp: Float = Float.MAX_VALUE): Metrics {
        val s = scale(widthDp)
        val pitch = min(ROW_PITCH * s, maxRowPitchDp)
        val v = pitch / ROW_PITCH
        val keyH = KEY_HEIGHT * v
        val margin = MARGIN * s
        val gap = GAP * s
        val fill = (widthDp - 2 * margin - 9 * gap) / 10f
        val letter = min(fill, keyH * MAX_LETTER_ASPECT).coerceAtLeast(1f)
        val content = 10 * letter + 9 * gap + 2 * margin
        return Metrics(
            scale = s, vScale = v, margin = margin, gap = gap,
            keyHeight = keyH, rowPitch = pitch,
            letterWidth = letter, sideWidth = letter * SIDE_RATIO,
            bottomKeyWidth = 1.25f * (letter + gap) - gap,
            returnWidth = 2.5f * (letter + gap) - gap,
            radius = RADIUS * v,
            lowerSize = LOWER_SIZE * v, upperSize = UPPER_SIZE * v,
            contentWidth = min(widthDp, content),
        )
    }

    // MARK: colours (ARGB), iOS 27.2's own, measured on the simulator 2026-12-13:
    // light #E2E3E8 sheet / white keys / #DBDBDB pressed; dark #222223 sheet /
    // #464646 keys / #3C3C3C pressed (iOS 27 presses dark keys darker).

    const val LIGHT_BOARD = 0xFFE2E3E8.toInt()
    const val LIGHT_KEY = 0xFFFFFFFF.toInt()
    const val LIGHT_INK = 0xFF000000.toInt()
    const val DARK_BOARD = 0xFF222223.toInt()
    const val DARK_KEY = 0xFF464646.toInt()
    const val DARK_INK = 0xFFFFFFFF.toInt()
    const val LIGHT_KEY_PRESSED = 0xFFDBDBDB.toInt()
    const val DARK_KEY_PRESSED = 0xFF3C3C3C.toInt()

    fun board(dark: Boolean) = if (dark) DARK_BOARD else LIGHT_BOARD
    fun key(dark: Boolean) = if (dark) DARK_KEY else LIGHT_KEY
    fun ink(dark: Boolean) = if (dark) DARK_INK else LIGHT_INK
    fun keyPressed(dark: Boolean) = if (dark) DARK_KEY_PRESSED else LIGHT_KEY_PRESSED
}
