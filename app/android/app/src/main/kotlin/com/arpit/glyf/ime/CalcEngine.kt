package com.arpit.glyf.ime

import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode
import kotlin.math.abs

/**
 * The keyboard Calculator's arithmetic (Arpit, 2026-12-13: a Calculator app
 * on the free plan, simple and scientific with a toggle). The rules are
 * shared/calc/cases.json's "about", word for word, and CalcEngineTest runs
 * every case there, as the iPhone's CalcEngine.swift does:
 *
 *  - implicit multiplication (2π, 3(4+1));
 *  - ^ is right-associative and binds tighter than unary minus (−2^2 = −4);
 *  - % divides the number before it by 100 (200×15% = 30);
 *  - ! is the factorial of a whole number 0..170;
 *  - brackets left open are closed at the end ("(2+3" = 5);
 *  - e is Euler's number; trig in degrees when [evaluate]'s `degrees` is on.
 *
 * Pure: the panel (CalculatorPanelView) only builds the text.
 */
object CalcEngine {

    private val FUNCTIONS = setOf("sin", "cos", "tan", "asin", "acos", "atan", "ln", "log")

    private sealed class Tok {
        data class Num(val v: Double) : Tok()
        data class Op(val c: Char) : Tok()
        data class Fn(val name: String) : Tok()
    }

    private class Bad : Exception()

    /** The value of [expr] as the keys typed it, or null when it doesn't
     *  read (an operator at the end, a stray bracket) or has no finite
     *  value (1÷0, √(−4)). */
    fun evaluate(expr: String, degrees: Boolean = false): Double? {
        val toks = tokens(expr) ?: return null
        if (toks.isEmpty()) return null
        return try {
            val p = Parser(toks, degrees)
            val v = p.expression()
            if (p.i != toks.size) return null
            v.takeIf { it.isFinite() }
        } catch (_: Bad) {
            null
        }
    }

    /** The result line: null for no value (the panel says Error), "0" for
     *  anything under 1e-12, ten significant digits, and an exponent
     *  ("1.23456789e14", "2e-7") from 1e10 up and under 1e-4. Never "-0". */
    fun format(v: Double): String? {
        if (!v.isFinite()) return null
        if (abs(v) < 1e-12) return "0"
        // The exact binary value, rounded once: what printf's %.9e does.
        val r = BigDecimal(v).round(MathContext(10, RoundingMode.HALF_EVEN))
        val e = r.precision() - r.scale() - 1
        val out = if (e >= 10 || e < -4) {
            val mantissa = r.movePointLeft(e).stripTrailingZeros().toPlainString()
            "${mantissa}e$e"
        } else {
            r.stripTrailingZeros().toPlainString()
        }
        return if (out == "-0") "0" else out
    }

    // MARK: reading

    private fun tokens(s: String): List<Tok>? {
        val out = mutableListOf<Tok>()
        var i = 0
        while (i < s.length) {
            val c = s[i]
            when {
                c.isWhitespace() -> i++
                c.isDigit() || c == '.' -> {
                    val start = i
                    while (i < s.length && (s[i].isDigit() || s[i] == '.')) i++
                    val text = s.substring(start, i)
                    if (text.count { it == '.' } > 1 || text == ".") return null
                    out.add(Tok.Num(text.toDouble()))
                }
                c == 'π' -> { out.add(Tok.Num(Math.PI)); i++ }
                c.isLetter() -> {
                    val start = i
                    while (i < s.length && s[i].isLetter() && s[i] != 'π') i++
                    var word = s.substring(start, i).lowercase()
                    // "2e", "eπ", "esin": e is Euler's number wherever it stands alone.
                    while (word.isNotEmpty()) {
                        val fn = FUNCTIONS.filter { word.startsWith(it) }.maxByOrNull { it.length }
                        when {
                            fn != null -> { out.add(Tok.Fn(fn)); word = word.substring(fn.length) }
                            word.startsWith("pi") -> { out.add(Tok.Num(Math.PI)); word = word.substring(2) }
                            word.startsWith("e") -> { out.add(Tok.Num(Math.E)); word = word.substring(1) }
                            else -> return null
                        }
                    }
                }
                else -> {
                    val op = when (c) {
                        '+' -> '+'
                        '−', '-', '–' -> '-'
                        '×', '*' -> '*'
                        '÷', '/' -> '/'
                        '^', '%', '!', '(', ')', '√' -> c
                        else -> return null
                    }
                    out.add(Tok.Op(op)); i++
                }
            }
        }
        return out
    }

    private class Parser(val toks: List<Tok>, val degrees: Boolean) {
        var i = 0

        private fun peek(): Tok? = toks.getOrNull(i)
        private fun isOp(c: Char) = (peek() as? Tok.Op)?.c == c

        /** Something that can start a value, so a value before it multiplies. */
        private fun startsValue(): Boolean = when (val t = peek()) {
            is Tok.Num, is Tok.Fn -> true
            is Tok.Op -> t.c == '(' || t.c == '√'
            null -> false
        }

        fun expression(): Double {
            var v = term()
            while (true) {
                v = when {
                    isOp('+') -> { i++; v + term() }
                    isOp('-') -> { i++; v - term() }
                    else -> return v
                }
            }
        }

        private fun term(): Double {
            var v = unary()
            while (true) {
                v = when {
                    isOp('*') -> { i++; v * unary() }
                    isOp('/') -> { i++; v / unary() }
                    // 2π, 3(4+1), 2sin(30): side by side is times.
                    startsValue() -> v * unary()
                    else -> return v
                }
            }
        }

        /** A sign binds looser than ^: −2^2 is −(2^2). */
        private fun unary(): Double = when {
            isOp('-') -> { i++; -unary() }
            isOp('+') -> { i++; unary() }
            else -> power()
        }

        /** Right-associative: 2^3^2 is 2^9. The exponent may carry a sign. */
        private fun power(): Double {
            val base = postfix()
            if (isOp('^')) {
                i++
                return Math.pow(base, unary())
            }
            return base
        }

        private fun postfix(): Double {
            var v = primary()
            while (true) {
                v = when {
                    isOp('%') -> { i++; v / 100 }
                    isOp('!') -> { i++; factorial(v) }
                    else -> return v
                }
            }
        }

        private fun primary(): Double {
            val t = peek() ?: throw Bad()
            i++
            return when (t) {
                is Tok.Num -> t.v
                is Tok.Fn -> apply(t.name, unary())
                is Tok.Op -> when (t.c) {
                    '(' -> {
                        val v = expression()
                        // A bracket left open closes at the end.
                        if (isOp(')')) i++ else if (peek() != null) throw Bad()
                        v
                    }
                    '√' -> Math.sqrt(unary())
                    else -> throw Bad()
                }
            }
        }

        private fun apply(fn: String, x: Double): Double {
            val inRad = if (degrees) Math.toRadians(x) else x
            fun out(r: Double) = if (degrees) Math.toDegrees(r) else r
            return when (fn) {
                "sin" -> Math.sin(inRad)
                "cos" -> Math.cos(inRad)
                "tan" -> Math.tan(inRad)
                "asin" -> out(Math.asin(x))
                "acos" -> out(Math.acos(x))
                "atan" -> out(Math.atan(x))
                "ln" -> Math.log(x)
                "log" -> Math.log10(x)
                else -> throw Bad()
            }
        }

        private fun factorial(v: Double): Double {
            if (v < 0 || v > 170 || v != Math.floor(v)) return Double.NaN
            var r = 1.0
            for (k in 2..v.toInt()) r *= k
            return r
        }
    }
}
