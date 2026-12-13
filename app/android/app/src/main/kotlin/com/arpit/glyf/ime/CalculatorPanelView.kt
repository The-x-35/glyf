package com.arpit.glyf.ime

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

/**
 * The Calculator app over the keys (Arpit, 2026-12-13: free, "simple +
 * scientific with a toggle"): ✕, Simple | Scientific and Insert along the
 * top, the sum being typed over its answer, then the keypad. Simple is the
 * phone calculator's grid; Scientific adds three columns at its left (2nd
 * turns sin cos tan into asin acos atan; Deg/Rad picks the angle unit).
 * Insert types the answer into the field. The arithmetic is CalcEngine's,
 * the key presses CalcInput's, so both are unit-tested without a view.
 */
@SuppressLint("ViewConstructor", "SetTextI18n")
class CalculatorPanelView(
    ctx: Context,
    private val palette: GlyfKeyboardView.KeyPalette,
    /** "simple" or "scientific", as last left (settings `calcMode`). */
    mode: String,
    private val onMode: (String) -> Unit,
    private val onInsert: (String) -> Unit,
    private val onClose: () -> Unit,
) : FrameLayout(ctx) {

    private var scientific = mode == "scientific"
    private var expr = ""
    /** The line over the answer after =: "12×3 =". */
    private var done: String? = null
    private var failed = false
    private var second = false
    /** Degrees, as the iPhone's own Calculator starts. */
    private var degrees = true

    private val exprText = TextView(ctx)
    private val resultText = TextView(ctx)
    private val pad = LinearLayout(ctx)
    private val toggle = LinearLayout(ctx)
    private val insert = TextView(ctx)

    private fun dp(v: Float) = (v * resources.displayMetrics.density).toInt()

    init {
        setBackgroundColor(palette.board)
        val body = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(6f), dp(4f), dp(6f), dp(6f))
        }
        addView(body, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        val top = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        top.addView(TextView(ctx).apply {
            text = "✕"
            Glass.style(this, 16f, Glass.REGULAR, palette.inkSoft)
            setPadding(dp(6f), dp(2f), dp(10f), dp(2f))
            contentDescription = "Close"
            setTag(com.arpit.glyf.R.id.qa_id, "calc:close")
            setOnClickListener { onClose() }
        })
        toggle.orientation = LinearLayout.HORIZONTAL
        toggle.background = Glass.pill(Glass.fillSoft)
        toggle.setPadding(dp(2f), dp(2f), dp(2f), dp(2f))
        top.addView(toggle, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(28f)))
        top.addView(View(ctx), LinearLayout.LayoutParams(0, 1, 1f))
        insert.apply {
            text = "Insert"
            Glass.style(this, 14f, Glass.SEMIBOLD, Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(dp(14f), 0, dp(14f), 0)
            background = Glass.pill(Glass.accentPrimary)
            setTag(com.arpit.glyf.R.id.qa_id, "calc:insert")
            setOnClickListener { answer()?.let(onInsert) }
        }
        top.addView(insert, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(28f)))
        body.addView(top, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(32f)))

        exprText.apply {
            Glass.style(this, 14f, Glass.REGULAR, palette.inkSoft)
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.START
            setTag(com.arpit.glyf.R.id.qa_id, "calc:expr")
        }
        resultText.apply {
            Glass.style(this, 26f, Glass.SEMIBOLD, palette.ink)
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.START
            setTag(com.arpit.glyf.R.id.qa_id, "calc:result")
        }
        body.addView(exprText, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(18f)).apply {
            leftMargin = dp(8f); rightMargin = dp(8f)
        })
        body.addView(resultText, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(32f)).apply {
            leftMargin = dp(8f); rightMargin = dp(8f); bottomMargin = dp(4f)
        })
        pad.orientation = LinearLayout.VERTICAL
        body.addView(pad, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
        build()
    }

    // MARK: building

    private fun build() {
        toggle.removeAllViews()
        for ((id, title) in listOf("simple" to "Simple", "scientific" to "Scientific")) {
            val on = (id == "scientific") == scientific
            toggle.addView(TextView(context).apply {
                text = title
                Glass.style(this, 13f, if (on) Glass.SEMIBOLD else Glass.REGULAR,
                    if (on) Glass.textPrimary else Glass.textSecondary)
                gravity = Gravity.CENTER
                setPadding(dp(12f), 0, dp(12f), 0)
                if (on) background = Glass.pill(Glass.surfaceCard)
                setTag(com.arpit.glyf.R.id.qa_id, "calc:mode:$id")
                setOnClickListener {
                    if (on) return@setOnClickListener
                    scientific = id == "scientific"
                    onMode(id)
                    build()
                }
            }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.MATCH_PARENT))
        }
        pad.removeAllViews()
        val simple = listOf(
            listOf("C", "⌫", "%", "÷"),
            listOf("7", "8", "9", "×"),
            listOf("4", "5", "6", "−"),
            listOf("1", "2", "3", "+"),
            listOf("±", "0", ".", "="),
        )
        val sci = listOf(
            listOf("2nd", "(", ")"),
            if (second) listOf("asin", "acos", "atan") else listOf("sin", "cos", "tan"),
            listOf("ln", "log", "√"),
            listOf("x²", "xʸ", "!"),
            listOf("π", "e", if (degrees) "Deg" else "Rad"),
        )
        for (r in simple.indices) {
            val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
            val keys = if (scientific) sci[r] + simple[r] else simple[r]
            for ((c, k) in keys.withIndex()) {
                val sciKey = scientific && c < 3
                row.addView(key(k, sciKey), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f).apply {
                    setMargins(dp(2.5f), dp(2.5f), dp(2.5f), dp(2.5f))
                })
            }
            pad.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
        }
        render()
    }

    private fun key(label: String, sciKey: Boolean): View {
        val operator = label in setOf("÷", "×", "−", "+", "=")
        val fn = label in setOf("C", "⌫", "%", "±")
        val lit = (label == "2nd" && second)
        val fill = when {
            label == "=" -> Glass.accentPrimary
            lit -> Glass.controlOn
            operator || fn || sciKey -> palette.fn
            else -> palette.key
        }
        val ink = when {
            label == "=" -> Color.WHITE
            lit -> Glass.controlOnText
            else -> palette.ink
        }
        return TextView(context).apply {
            text = label
            Glass.style(this, if (sciKey) 14f else if (operator) 21f else 19f, if (operator) Glass.MEDIUM else Glass.REGULAR, ink)
            gravity = Gravity.CENTER
            maxLines = 1
            background = StateListDrawable().apply {
                addState(intArrayOf(android.R.attr.state_pressed), face(if (label == "=") blend(fill, Color.BLACK, 0.15f) else palette.keyPressed))
                addState(intArrayOf(), face(fill))
            }
            contentDescription = spoken(label)
            setTag(com.arpit.glyf.R.id.qa_id, "calc:key:$label")
            setOnClickListener { tap(label) }
        }
    }

    private fun face(color: Int) = GradientDrawable().apply {
        cornerRadius = dp(Glass.RADIUS_KEY).toFloat()
        setColor(color)
    }

    private fun blend(a: Int, b: Int, t: Float) = Color.rgb(
        (Color.red(a) + (Color.red(b) - Color.red(a)) * t).toInt(),
        (Color.green(a) + (Color.green(b) - Color.green(a)) * t).toInt(),
        (Color.blue(a) + (Color.blue(b) - Color.blue(a)) * t).toInt())

    private fun spoken(label: String) = when (label) {
        "⌫" -> "Delete"; "±" -> "Plus or minus"; "÷" -> "Divide"; "×" -> "Multiply"
        "−" -> "Minus"; "+" -> "Plus"; "=" -> "Equals"; "√" -> "Square root"
        "x²" -> "Squared"; "xʸ" -> "Power"; "C" -> "Clear"; else -> label
    }

    // MARK: keys

    private fun tap(label: String) {
        // After =, a digit starts a new sum; an operator carries the answer on.
        if (done != null) {
            done = null
            if (failed || label.firstOrNull()?.isDigit() == true || label in setOf(".", "π", "e", "(", "√") ||
                label in setOf("sin", "cos", "tan", "asin", "acos", "atan", "ln", "log")) expr = ""
            failed = false
        }
        expr = when (label) {
            "C" -> ""
            "⌫" -> CalcInput.backspace(expr)
            "±" -> CalcInput.toggleSign(expr)
            "=" -> { equals(); return }
            "2nd" -> { second = !second; build(); return }
            "Deg", "Rad" -> { degrees = !degrees; build(); return }
            "x²" -> CalcInput.press(expr, "^2")
            "xʸ" -> CalcInput.press(expr, "^")
            "sin", "cos", "tan", "asin", "acos", "atan", "ln", "log" -> CalcInput.press(expr, "$label(")
            else -> CalcInput.press(expr, label)
        }
        render()
    }

    private fun equals() {
        if (expr.isEmpty()) return
        val v = CalcEngine.evaluate(expr, degrees)
        done = "$expr ="
        if (v == null || CalcEngine.format(v) == null) {
            failed = true
        } else {
            expr = CalcInput.digits(v)
        }
        render()
    }

    /** The answer Insert types: the sum's value now, or nothing. */
    private fun answer(): String? {
        if (failed) return null
        return CalcEngine.evaluate(expr, degrees)?.let { CalcEngine.format(it) }
    }

    private fun render() {
        val live = if (expr.isEmpty()) null else CalcEngine.evaluate(expr, degrees)?.let { CalcEngine.format(it) }
        if (done != null) {
            exprText.text = done
            resultText.text = if (failed) "Error" else live ?: expr
        } else {
            exprText.text = expr
            resultText.text = live ?: if (expr.isEmpty()) "0" else ""
        }
        val can = answer() != null
        insert.alpha = if (can) 1f else 0.45f
        insert.isEnabled = can
    }
}
