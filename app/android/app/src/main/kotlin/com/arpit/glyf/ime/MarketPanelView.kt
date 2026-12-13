package com.arpit.glyf.ime

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Executors

/**
 * A token's market card over the keys, the twin of MarketSurface.swift:
 * "$bonk" or "$apple" on the strip, a tap on Chart, and CoinGecko's price,
 * a line for 1H / 24H / 7D / 30D (drag along it to read a point), the
 * market cap, volume and liquidity, the worst safety flag, and Buy and Sell
 * under it. Buy and Sell open the pay panel; Phantom signs, as always.
 */
@SuppressLint("ViewConstructor", "SetTextI18n", "ClickableViewAccessibility")
class MarketPanelView(
    ctx: Context,
    private val palette: GlyfKeyboardView.KeyPalette,
    private val backendURL: String,
    val mint: String,
    /** The strip's ticker ("BONK"), shown until CoinGecko names it. */
    symbol: String,
    /** The strip's price ("$0.00002"), shown until the card answers. */
    price: String?,
    private val onBuy: (symbol: String, price: String?) -> Unit,
    private val onSell: (symbol: String) -> Unit,
    /** With the Crypto app switched off (settings `cryptoApp`), a small
     *  "More crypto tools" that switches it back on and opens it (Arpit,
     *  2026-12-13: the switch hides only the app; prices and this card stay). */
    private val onMoreTools: (() -> Unit)? = null,
) : FrameLayout(ctx) {

    companion object {
        private val pool = Executors.newFixedThreadPool(2)
        val RANGES = listOf("1h" to "1H", "1d" to "24H", "7d" to "7D", "30d" to "30D")
        const val UP = 0xFF30C85E.toInt()
        const val DOWN = 0xFFFF453A.toInt()

        /** The move over a line, first point to last, in percent. */
        fun change(points: List<Double>): Double? {
            val first = points.firstOrNull() ?: return null
            val last = points.lastOrNull() ?: return null
            return if (first > 0) (last - first) / first * 100 else null
        }

        /** "+4.21%", "-0.8%": a move as the pill shows it. */
        fun pct(v: Double): String {
            val digits = if (kotlin.math.abs(v) >= 10) "%.1f" else "%.2f"
            return (if (v >= 0) "+" else "") + digits.format(v) + "%"
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var symbol = symbol.uppercase()
    private var range = "1d"
    private var points: List<Double> = emptyList()
    private var priceUsd: Double? = null
    private var loading = true
    private var failed = false
    private val requests = mutableMapOf<String, List<Double>>()

    private val nameText = label("", 13f, false, palette.inkSoft)
    private val priceText = label(price ?: "", 24f, true, palette.ink)
    private val changePill = label("", 12f, true, Color.WHITE)
    private val chart = LineChart(ctx)
    private val statsText = label("", 11f, false, palette.inkSoft)
    private val flagText = label("", 11f, false, 0xFFE8A33D.toInt())
    private val rangeButtons = mutableListOf<TextView>()
    private val buy = button("Buy", UP)
    private val sell = button("Sell", DOWN)

    init {
        val body = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14), dp(8), dp(14), dp(10))
        }
        // Price, the token's name under it, and the move over the range.
        val top = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val names = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        priceText.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        priceText.setTag(com.arpit.glyf.R.id.qa_id, "market:price")
        names.addView(priceText)
        names.addView(nameText)
        top.addView(names, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        changePill.setPadding(dp(8), dp(3), dp(8), dp(3))
        changePill.setTag(com.arpit.glyf.R.id.qa_id, "market:change")
        top.addView(changePill)
        body.addView(top)

        chart.setTag(com.arpit.glyf.R.id.qa_id, "market:chart")
        chart.onScrub = { i ->
            if (i == null) showPrice() else points.getOrNull(i)?.let { priceText.text = Smart.price(it) }
        }
        body.addView(chart, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f).apply {
            topMargin = dp(4); bottomMargin = dp(4)
        })

        // 1H 24H 7D 30D, and the credit CoinGecko asks for.
        val ranges = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        for ((id, title) in RANGES) {
            val b = label(title, 12f, true, palette.inkSoft).apply {
                gravity = Gravity.CENTER
                setPadding(dp(10), dp(4), dp(10), dp(4))
                setTag(com.arpit.glyf.R.id.qa_id, "market:range:$id")
                setOnClickListener { pick(id) }
            }
            rangeButtons.add(b)
            ranges.addView(b, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(26)).apply { marginEnd = dp(4) })
        }
        ranges.addView(View(ctx), LinearLayout.LayoutParams(0, 1, 1f))
        onMoreTools?.let { more ->
            ranges.addView(label("More crypto tools", 11f, true, palette.ink).apply {
                gravity = Gravity.CENTER
                setPadding(dp(10), 0, dp(10), 0)
                background = GradientDrawable().apply { cornerRadius = dp(13).toFloat(); setColor(palette.key) }
                setTag(com.arpit.glyf.R.id.qa_id, "market:moretools")
                setOnClickListener { more() }
            }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(26)).apply { marginEnd = dp(8) })
        }
        ranges.addView(label("CoinGecko", 10f, false, palette.inkSoft))
        body.addView(ranges)

        statsText.setPadding(0, dp(4), 0, 0)
        body.addView(statsText)
        flagText.visibility = View.GONE
        body.addView(flagText)

        val actions = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
        buy.setTag(com.arpit.glyf.R.id.qa_id, "market:buy")
        sell.setTag(com.arpit.glyf.R.id.qa_id, "market:sell")
        buy.setOnClickListener { onBuy(this.symbol, priceUsd?.let { Smart.price(it) } ?: price) }
        sell.setOnClickListener { onSell(this.symbol) }
        actions.addView(buy, LinearLayout.LayoutParams(0, dp(42), 1f).apply { marginEnd = dp(5) })
        actions.addView(sell, LinearLayout.LayoutParams(0, dp(42), 1f).apply { marginStart = dp(5) })
        body.addView(actions, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(8)
        })

        addView(body, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        setBackgroundColor(palette.board)
        nameText.text = this.symbol
        render()
        load()
    }

    // MARK: data

    private fun load() {
        http("$backendURL/market/card?mint=${enc(mint)}&range=$range") { obj ->
            loading = false
            val token = obj?.optJSONObject("token")
            if (token == null) { failed = points.isEmpty(); render(); return@http }
            token.optString("symbol").takeIf { it.isNotEmpty() }?.let { symbol = it.uppercase() }
            val name = token.optString("name")
            nameText.text = if (name.isNotEmpty() && !name.equals(symbol, true)) "$name · $symbol" else symbol
            priceUsd = token.optDouble("priceUsd").takeIf { !it.isNaN() }
            points = series(obj)
            requests[range] = points
            val stats = mutableListOf<String>()
            num(token, "marketCapUsd")?.let { stats.add("MCap $${PayPanelView.compact(it)}") }
            num(token, "volume24hUsd")?.let { stats.add("Vol 24h $${PayPanelView.compact(it)}") }
            num(token, "liquidityUsd")?.let { stats.add("Liq $${PayPanelView.compact(it)}") }
            statsText.text = stats.joinToString(" · ")
            val flag = token.optJSONObject("safety")?.optJSONArray("flags")?.optString(0)
            flagText.text = flag?.let { "⚠ $it" } ?: ""
            flagText.visibility = if (flag.isNullOrEmpty()) View.GONE else View.VISIBLE
            render()
        }
    }

    private fun pick(id: String) {
        if (id == range) return
        range = id
        requests[id]?.let { points = it; render(); return }
        loading = true
        render()
        http("$backendURL/market/chart?mint=${enc(mint)}&range=$id") { obj ->
            if (range != id) return@http
            loading = false
            val line = series(obj)
            if (line.isNotEmpty()) { points = line; requests[id] = line }
            render()
        }
    }

    private fun series(obj: JSONObject?): List<Double> {
        val arr = obj?.optJSONArray("points") ?: return emptyList()
        return (0 until arr.length()).map { arr.optDouble(it) }.filter { !it.isNaN() }
    }

    private fun num(o: JSONObject, key: String) = o.optDouble(key).takeIf { !it.isNaN() && it > 0 }

    // MARK: render

    private fun showPrice() {
        priceUsd?.let { priceText.text = Smart.price(it) }
    }

    private fun render() {
        showPrice()
        val move = change(points)
        val up = (move ?: 0.0) >= 0
        changePill.text = when {
            move != null -> pct(move) + " · " + RANGES.first { it.first == range }.second
            failed -> "No chart"
            else -> "…"
        }
        changePill.background = GradientDrawable().apply {
            cornerRadius = dp(10).toFloat()
            setColor(if (move == null) palette.key else if (up) UP else DOWN)
        }
        changePill.setTextColor(if (move == null) palette.inkSoft else Color.WHITE)
        chart.set(points, if (up) UP else DOWN, palette.inkSoft, loading)
        for ((i, b) in rangeButtons.withIndex()) {
            val on = RANGES[i].first == range
            b.setTextColor(if (on) palette.ink else palette.inkSoft)
            b.background = if (on) GradientDrawable().apply { cornerRadius = dp(13).toFloat(); setColor(palette.key) } else null
        }
    }

    // MARK: pieces

    private fun label(text: String, size: Float, bold: Boolean, color: Int) = TextView(context).apply {
        this.text = text; textSize = size; setTextColor(color); maxLines = 1
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    private fun button(text: String, color: Int) = TextView(context).apply {
        this.text = text; textSize = 16f; setTextColor(Color.WHITE)
        typeface = Typeface.DEFAULT_BOLD
        gravity = Gravity.CENTER
        background = GradientDrawable().apply { cornerRadius = dp(12).toFloat(); setColor(color) }
    }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")

    private fun http(url: String, done: (JSONObject?) -> Unit) {
        pool.execute {
            var conn: HttpURLConnection? = null
            val obj = try {
                conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 5000
                    readTimeout = 10000
                    BackendClient.session(this)
                }
                JSONObject(conn.inputStream.bufferedReader().readText()).takeIf { it.optBoolean("ok") }
            } catch (e: Exception) {
                android.util.Log.w("GlyfKB", "market $url: $e")
                null
            } finally {
                conn?.disconnect()
            }
            main.post { done(obj) }
        }
    }

    /** The price line: a stroke, a fill fading under it, a dot at the end,
     *  and a finger dragged along it reads the price at that point. */
    class LineChart(ctx: Context) : View(ctx) {
        var onScrub: ((Int?) -> Unit)? = null
        private var points: List<Double> = emptyList()
        private var color = UP
        private var faint = Color.GRAY
        private var loading = false
        private var scrub: Int? = null
        private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE; strokeJoin = Paint.Join.ROUND; strokeCap = Paint.Cap.ROUND
        }
        private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        private val dot = Paint(Paint.ANTI_ALIAS_FLAG)
        private val guide = Paint(Paint.ANTI_ALIAS_FLAG)

        fun set(points: List<Double>, color: Int, faint: Int, loading: Boolean) {
            this.points = points; this.color = color; this.faint = faint; this.loading = loading
            invalidate()
        }

        private fun d(v: Float) = v * resources.displayMetrics.density

        private fun xy(i: Int, lo: Double, hi: Double): Pair<Float, Float> {
            val pad = d(4f)
            val w = width - pad * 2
            val h = height - pad * 2
            val x = pad + if (points.size > 1) w * i / (points.size - 1) else w / 2
            val span = if (hi > lo) hi - lo else 1.0
            val y = pad + h - (h * ((points[i] - lo) / span)).toFloat()
            return x to y
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            if (points.size < 2) {
                guide.color = faint; guide.alpha = 60; guide.strokeWidth = d(1f)
                canvas.drawLine(0f, height / 2f, width.toFloat(), height / 2f, guide)
                return
            }
            val lo = points.min()
            val hi = points.max()
            val line = Path()
            for (i in points.indices) {
                val (x, y) = xy(i, lo, hi)
                if (i == 0) line.moveTo(x, y) else line.lineTo(x, y)
            }
            val area = Path(line)
            area.lineTo(xy(points.size - 1, lo, hi).first, height.toFloat())
            area.lineTo(xy(0, lo, hi).first, height.toFloat())
            area.close()
            val faded = color and 0x00FFFFFF
            fill.shader = LinearGradient(0f, 0f, 0f, height.toFloat(), faded or 0x44000000, faded, Shader.TileMode.CLAMP)
            canvas.drawPath(area, fill)
            stroke.color = color
            stroke.alpha = if (loading) 110 else 255
            stroke.strokeWidth = d(2f)
            canvas.drawPath(line, stroke)
            val at = scrub ?: (points.size - 1)
            val (x, y) = xy(at, lo, hi)
            if (scrub != null) {
                guide.color = faint; guide.alpha = 140; guide.strokeWidth = d(1f)
                canvas.drawLine(x, 0f, x, height.toFloat(), guide)
            }
            dot.color = color
            canvas.drawCircle(x, y, d(3.5f), dot)
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            if (points.size < 2) return false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                    parent?.requestDisallowInterceptTouchEvent(true)
                    val f = ((event.x - d(4f)) / (width - d(8f))).coerceIn(0f, 1f)
                    scrub = Math.round(f * (points.size - 1))
                    onScrub?.invoke(scrub)
                    invalidate()
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    scrub = null
                    onScrub?.invoke(null)
                    invalidate()
                }
            }
            return true
        }
    }
}
