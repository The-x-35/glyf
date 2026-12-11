package com.arpit.glyf.ime

import com.arpit.glyf.ime.typing.GlydTrie
import com.arpit.glyf.ime.typing.TypingEngine
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs
import kotlin.math.hypot

/** The keys' invisible tap areas (Arpit, 2026-12-11: "apple increases the
 *  key tap area based on suggestion so typing feels really smooth while ours
 *  still feel jammy"). Runs shared/typing/key-targets.json, the same file
 *  iOS's KeyTargetsTests runs. */
class KeyTargetsTest {

    private val sharedDir: File by lazy {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null && !File(dir, "shared/typing/key-targets.json").exists()) dir = dir.parentFile
        File(requireNotNull(dir) { "shared/typing not found" }, "shared/typing")
    }
    private val cases by lazy { JSONObject(File(sharedDir, "key-targets.json").readText()) }

    private val pitch = 40f
    private val rowPitch = 54f
    private val rows = listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")
    private val offsets = floatArrayOf(0f, 0.5f, 1.5f)
    private val names = rows.joinToString("").map { it.toString() }
    private val xs = FloatArray(names.size)
    private val ys = FloatArray(names.size)
    private val letters: Array<Int?> = Array(names.size) { names[it][0].code }

    init {
        var i = 0
        for ((r, row) in rows.withIndex()) for (k in row.indices) {
            xs[i] = (k + 0.5f + offsets[r]) * pitch
            ys[i] = (r + 0.5f) * rowPitch
            i++
        }
    }

    private fun nearest(x: Float, y: Float): Int = names.indices.minByOrNull {
        hypot((xs[it] - x) / pitch, (ys[it] - y) / rowPitch)
    }!!

    @Test fun sharedTargetCases() {
        val failures = mutableListOf<String>()
        val targets = cases.getJSONArray("targets")
        for (n in 0 until targets.length()) {
            val c = targets.getJSONObject(n)
            val on = names.indexOf(c.getString("on"))
            val x = xs[on] + c.getDouble("dx").toFloat() * pitch
            val y = ys[on] + c.getDouble("dy").toFloat() * rowPitch
            val odds = if (c.isNull("odds")) null else c.getJSONObject("odds").let { o ->
                o.keys().asSequence().associate { it[0].code to o.getDouble(it).toFloat() }
            }
            val got = KeyTargets.resolve(x, y, nearest(x, y), xs, ys, letters, odds, pitch, rowPitch)
            if (names[got] != c.getString("expect")) failures += "${c.getString("name")}: typed ${names[got]}, wanted ${c.getString("expect")}"
        }
        assertTrue(failures.joinToString("\n", prefix = "\n"), failures.isEmpty())
    }

    @Test fun onlyLettersTakePart() {
        val l = letters.copyOf()
        l[1] = null
        val got = KeyTargets.resolve(xs[1] + 0.4f * pitch, ys[1], 1, xs, ys, l, mapOf('e'.code to 0.9f), pitch, rowPitch)
        assertEquals(1, got)
    }

    @Test fun everyKeyKeepsItsCoreUnderAnyOdds() {
        for (i in names.indices) {
            val odds = names.indices.filter { it != i }.associate { letters[it]!! to 1f }
            var fx = -0.24f
            while (fx <= 0.24f) {
                var fy = -0.24f
                while (fy <= 0.24f) {
                    val got = KeyTargets.resolve(xs[i] + fx * pitch, ys[i] + fy * rowPitch, i, xs, ys, letters, odds, pitch, rowPitch)
                    assertEquals("${names[i]} lost its core at ($fx, $fy)", i, got)
                    fy += 0.04f
                }
                fx += 0.04f
            }
        }
    }

    @Test fun sharedOddsCases() {
        val dict = File(sharedDir.parentFile.parentFile, "app/dict/en.glyd")
        org.junit.Assume.assumeTrue("app/dict/en.glyd not built", dict.exists())
        val engine = TypingEngine(GlydTrie.mapped(dict)!!)
        val failures = mutableListOf<String>()
        val list = cases.getJSONArray("odds")
        for (n in 0 until list.length()) {
            val c = list.getJSONObject(n)
            val typed = c.getString("typed")
            val previous = if (c.isNull("previous")) null else c.getString("previous")
            val odds = engine.nextLetterOdds(typed, previous)
            val label = "\"$typed\" after ${previous ?: "nothing"}"
            if (c.optBoolean("none")) { if (odds != null) failures += "$label: wanted no odds"; continue }
            if (odds == null) { failures += "$label: no odds"; continue }
            val total = odds.values.sum()
            if (abs(total - 1f) > 0.001f) failures += "$label: odds add up to $total"
            val more = c.getString("more")[0].code
            val less = c.getString("less")[0].code
            if ((odds[more] ?: 0f) <= (odds[less] ?: 0f)) failures += "$label: ${c.getString("more")} not above ${c.getString("less")}"
        }
        assertTrue(failures.joinToString("\n", prefix = "\n"), failures.isEmpty())
    }
}
