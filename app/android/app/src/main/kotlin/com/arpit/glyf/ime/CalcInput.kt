package com.arpit.glyf.ime

import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode

/**
 * What a Calculator key does to the expression line, kept apart from the
 * view so CalcInputTest can press keys: an operator after an operator
 * replaces it, ⌫ takes a whole function name back ("sin("), ± flips the
 * sign of the number being typed, and a result carries on as digits the
 * engine reads back (never "1e14", where e is Euler's number).
 */
object CalcInput {

    private const val BINARY = "+−×÷"
    private val FUNCTIONS = listOf("asin(", "acos(", "atan(", "sin(", "cos(", "tan(", "ln(", "log(")

    /** [key] pressed on [expr]: a digit, ".", an operator, "%", "!", "(",
     *  ")", "π", "e", "√", "^", "^2", or a function ("sin(" …). */
    fun press(expr: String, key: String): String {
        val last = expr.lastOrNull()
        return when {
            key.length == 1 && key[0] in BINARY -> when {
                // A minus may start a number: first, or after ( × ÷ ^.
                key == "−" && (last == null || last in "(×÷^") -> expr + key
                last == null -> expr
                last in BINARY -> if (expr.length == 1) expr else expr.dropLast(1) + key
                else -> expr + key
            }
            key == "." -> {
                val tail = expr.takeLastWhile { it.isDigit() || it == '.' }
                when {
                    tail.contains('.') -> expr
                    tail.isEmpty() -> expr + "0."
                    else -> expr + key
                }
            }
            else -> expr + key
        }
    }

    /** ⌫: the last character, or the whole function name it ends. */
    fun backspace(expr: String): String {
        FUNCTIONS.firstOrNull { expr.endsWith(it) }?.let { return expr.dropLast(it.length) }
        return expr.dropLast(1)
    }

    /** ±: the number at the end turns negative or back; nothing typed, a minus. */
    fun toggleSign(expr: String): String {
        if (expr.isEmpty()) return "−"
        val number = expr.takeLastWhile { it.isDigit() || it == '.' || it == 'π' || it == 'e' }
        if (number.isEmpty()) return if (expr.last() in BINARY + "(^") press(expr, "−") else expr
        val start = expr.length - number.length
        val before = expr.substring(0, start)
        // A sign of its own (first, or after an operator or a bracket) comes off.
        if (before.endsWith("−") && (before.length == 1 || before[before.length - 2] in BINARY + "(^"))
            return before.dropLast(1) + number
        return before + "−" + number
    }

    /** A result as keys would type it: plain digits, a − for minus, ten
     *  significant digits ("123456789000000", "0.0000002"). */
    fun digits(v: Double): String {
        if (!v.isFinite()) return ""
        if (kotlin.math.abs(v) < 1e-12) return "0"
        val r = BigDecimal(v).round(MathContext(10, RoundingMode.HALF_EVEN)).stripTrailingZeros().toPlainString()
        return r.replace("-", "−")
    }
}
