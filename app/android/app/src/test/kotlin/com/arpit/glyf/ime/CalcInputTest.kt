package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Test

/** The Calculator's keys on the expression line (CalcInput): what each
 *  press leaves, and that a result carries on as digits CalcEngine reads. */
class CalcInputTest {

    private fun keys(vararg k: String) = k.fold("") { e, key -> CalcInput.press(e, key) }

    @Test fun operatorsReplaceEachOther() {
        assertEquals("2+", keys("2", "×", "+"))
        assertEquals("", keys("+"))
        assertEquals("−", keys("−"))
        assertEquals("−", keys("−", "+"))
        assertEquals("2×−", keys("2", "×", "−"))
        assertEquals("(−", keys("(", "−"))
    }

    @Test fun oneDotANumber() {
        assertEquals("0.", keys("."))
        assertEquals("1.5", keys("1", ".", "5", "."))
        assertEquals("1.5+0.", keys("1", ".", "5", "+", "."))
    }

    @Test fun backspaceTakesAFunctionWhole() {
        assertEquals("2+", CalcInput.backspace("2+sin("))
        assertEquals("2+", CalcInput.backspace("2+asin("))
        assertEquals("2", CalcInput.backspace("2+"))
        assertEquals("", CalcInput.backspace(""))
    }

    @Test fun signFlips() {
        assertEquals("−", CalcInput.toggleSign(""))
        assertEquals("−5", CalcInput.toggleSign("5"))
        assertEquals("5", CalcInput.toggleSign("−5"))
        assertEquals("3×−5", CalcInput.toggleSign("3×5"))
        assertEquals("3×5", CalcInput.toggleSign("3×−5"))
        assertEquals("3−−5", CalcInput.toggleSign("3−5"))
        assertEquals("3−", CalcInput.toggleSign("3+"))
    }

    @Test fun resultsCarryOnAsDigits() {
        assertEquals("123456789000000", CalcInput.digits(123456789.0 * 1000000))
        assertEquals("0.0000002", CalcInput.digits(2e-7))
        assertEquals("−3", CalcInput.digits(-3.0))
        assertEquals("0.3333333333", CalcInput.digits(1.0 / 3))
        assertEquals("0", CalcInput.digits(1e-15))
        // Read back, each is the same number.
        for (v in listOf(123456789.0 * 1000000, 2e-7, -3.0, 2.5e10, 6.283185307))
            assertEquals(CalcEngine.format(v), CalcEngine.format(CalcEngine.evaluate(CalcInput.digits(v))!!))
        assertEquals("6", CalcEngine.format(CalcEngine.evaluate(keys("−3", "×", "−", "2"))!!))
    }
}
