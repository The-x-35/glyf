package com.arpit.glyf.ime

import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min

/**
 * Apple's invisible key targets (US 8,232,973, Kocienda et al.): the keys
 * look the same, but the letter likeliest to come next quietly owns more of
 * the glass around it, so "th" + a touch on the line between w and e types
 * e. The "anchored" kind from Microsoft Research's study of key-target
 * resizing (Gunawardana, Paek, Meek 2010): every key keeps a core that
 * always types it, so an unlikely letter is never out of reach.
 *
 * A touch model (a Gaussian around the key meant, σ in each axis's pitch)
 * times the typing engine's letter odds (TypingEngine.nextLetterOdds), the
 * odds' pull capped so a border moves at most [MAX_SHIFT] of a pitch and
 * only toward a key the odds prefer. KeyTargets.swift is the iOS twin;
 * shared/typing/key-targets.json holds cases both suites run, and the
 * constants were tuned on iOS's KeyTargetsSimTests (2026-12-11).
 */
object KeyTargets {
    const val SIGMA = 0.45f
    const val MAX_SHIFT = 0.26f
    const val CORE = 0.25f
    const val WEIGHT = 0.3f
    const val FLOOR = 1e-4f

    /** The key a touch types. [base] is plain geometry's answer; [centresX]
     *  / [centresY] the keys' centres and [letters] each key's lowercase
     *  code point (null for every key that is not a letter), in pixels with
     *  [pitch] across a row and [rowPitch] down. */
    fun resolve(x: Float, y: Float, base: Int, centresX: FloatArray, centresY: FloatArray,
                letters: Array<Int?>, odds: Map<Int, Float>?, pitch: Float, rowPitch: Float): Int {
        if (odds == null || pitch <= 0f || rowPitch <= 0f || base !in letters.indices) return base
        val baseLetter = letters[base] ?: return base
        val px = x / pitch
        val py = y / rowPitch
        fun dx(i: Int) = px - centresX[i] / pitch
        fun dy(i: Int) = py - centresY[i] / rowPitch
        // The anchor: the middle of a key is always that key.
        if (abs(dx(base)) <= CORE && abs(dy(base)) <= CORE) return base

        val twoSigma2 = 2 * SIGMA * SIGMA
        val cap = MAX_SHIFT / (SIGMA * SIGMA)
        fun prior(letter: Int) = WEIGHT * ln(max(odds[letter] ?: 0f, FLOOR))
        val basePrior = prior(baseLetter)
        fun score(i: Int, p: Float): Float {
            val a = dx(i); val b = dy(i)
            return -(a * a + b * b) / twoSigma2 + p
        }
        var best = base
        var bestScore = score(base, basePrior)
        for (i in letters.indices) {
            if (i == base) continue
            val letter = letters[i] ?: continue
            val a = dx(i); val b = dy(i)
            if (a * a + b * b >= 2.25f) continue // neighbours only
            val lift = prior(letter) - basePrior
            if (lift <= 0f) continue
            val s = score(i, basePrior + min(lift, cap))
            if (s > bestScore) { best = i; bestScore = s }
        }
        return best
    }
}
