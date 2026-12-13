package com.arpit.glyf.ime

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The Calculator's arithmetic: every case in shared/calc/cases.json (the
 *  iPhone's CalcEngineTests run the same file), and a few of the panel's own. */
class CalcEngineTest {

    private val cases: JSONObject by lazy {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null && !File(dir, "shared/calc/cases.json").exists()) dir = dir.parentFile
        JSONObject(File(requireNotNull(dir) { "shared/calc not found" }, "shared/calc/cases.json").readText())
    }

    private fun result(expr: String, deg: Boolean = false): String? =
        CalcEngine.evaluate(expr, deg)?.let { CalcEngine.format(it) }

    @Test fun everyCaseInTheFile() {
        val list = cases.getJSONArray("cases")
        assertTrue(list.length() >= 30)
        val failures = mutableListOf<String>()
        for (i in 0 until list.length()) {
            val c = list.getJSONObject(i)
            val expr = c.getString("expr")
            val deg = c.optBoolean("deg", false)
            val want = if (c.isNull("result")) null else c.getString("result")
            val got = result(expr, deg)
            if (got != want) failures.add("$expr (deg=$deg): want $want, got $got")
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    @Test fun formatting() {
        assertNull(CalcEngine.format(Double.NaN))
        assertNull(CalcEngine.format(Double.POSITIVE_INFINITY))
        assertEquals("0", CalcEngine.format(-0.0))
        assertEquals("0", CalcEngine.format(-1e-13))
        assertEquals("-1e-7", CalcEngine.format(-1e-7))
        assertEquals("1000", CalcEngine.format(1000.0))
        assertEquals("9999999999", CalcEngine.format(9999999999.0))
        assertEquals("1e10", CalcEngine.format(9999999999.9))
        assertEquals("0.0001", CalcEngine.format(0.0001))
    }

    @Test fun theKeysOwnSpellings() {
        assertEquals("6", result("2*3"))
        assertEquals("1.5", result("3/2"))
        assertEquals("-1", result("2-3"))
        assertEquals("8", result("2^3"))
        assertEquals("0.5", result("2^−1"))
        assertEquals("0.5", result("√(0.25)"))
        assertEquals("1", result("0!"))
        assertNull(result("171!"))
        assertNull(result("2.5!"))
        assertNull(result(""))
        assertNull(result("2+3)"))
        assertNull(result("1.2.3"))
        assertEquals("5.436563657", result("2e"))
        assertEquals("1", result("sin(90)+cos(90)", deg = true))
        assertEquals("45", result("atan(1)", deg = true))
        assertEquals("2", result("((1+1"))
    }
}
