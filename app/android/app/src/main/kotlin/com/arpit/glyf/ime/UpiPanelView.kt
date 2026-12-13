package com.arpit.glyf.ime

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.drawable.Drawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Pay with UPI over the keys (Arpit, 2026-12-13; India only): UPI ID and
 * amount, an optional name and note, and the app to pay in: the UPI apps
 * on this phone, each with its own logo and name (UpiLink.shownApps, at
 * most four), or "No UPI app on this phone" when there are none. A tap
 * copies the UPI ID and opens that app with the
 * upi://pay link (UpiLink): person-to-person links are declined since
 * NPCI's OC 76A, so the copied ID is what the person pastes there. The
 * fields are InlineFields the keys type into, one at a time, the panel
 * shrinking to that field over the keys (as the pot's payee does).
 */
@SuppressLint("ViewConstructor", "SetTextI18n")
class UpiPanelView(
    ctx: Context,
    private val palette: GlyfKeyboardView.KeyPalette,
    /** A field takes the keys (true, and whether it wants digits) or gives them back. */
    private val onTyping: (Boolean, Boolean) -> Unit,
    /** The UPI apps found on the phone, in the order shown (UpiLink.shownApps). */
    private val apps: List<UpiLink.App>,
    /** An app's own logo (PackageManager's), or null. */
    private val iconOf: (UpiLink.App) -> Drawable?,
    /** A copied UPI ID or link (UpiLink.parse), filled in from the start. */
    prefill: UpiLink.Payment? = null,
    /** Pay in [app] to [id] with [link]. */
    private val onPay: (app: UpiLink.App, id: String, link: String) -> Unit,
) : FrameLayout(ctx), StripField {

    enum class Field(val placeholder: String) {
        ID("UPI ID"), AMOUNT("Amount (₹)"), NAME("Name (optional)"), NOTE("Note (optional)")
    }

    private val values = mutableMapOf<Field, String>().withDefault { "" }
    private var editing: Field? = null
    private var problem: String? = null

    private val fields = Field.values().associateWith { f ->
        InlineField(ctx, f.placeholder).apply {
            setTag(com.arpit.glyf.R.id.qa_id, "upi:field:${f.name.lowercase()}")
            setOnClickListener { begin(f) }
        }
    }
    private val form = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
    private val problemText = TextView(ctx)
    private val editRow = LinearLayout(ctx)
    /** The field being typed, alone over the keys. */
    private val editField = InlineField(ctx, "").apply { setTag(com.arpit.glyf.R.id.qa_id, "upi:editing") }

    /** The keys type into the field being edited (GlyfIME feeds it). */
    val typing: StripField? get() = if (editing != null) this else null

    override val stripText: String get() = editing?.let { values.getValue(it) } ?: ""
    override fun setStripText(text: String) {
        val f = editing ?: return
        values[f] = when (f) {
            Field.AMOUNT -> PayPanelView.cleanAmount(text)
            Field.ID -> text.replace(" ", "")
            else -> text.take(80)
        }
        problem = null
        render()
    }
    override fun endStrip() {
        if (editing == null) return
        editing = null
        onTyping(false, false)
        render()
    }

    private fun dp(v: Float) = (v * resources.displayMetrics.density).toInt()

    init {
        setBackgroundColor(palette.board)
        form.setPadding(dp(10f), dp(2f), dp(10f), dp(8f))
        fun pair(a: Field, b: Field) = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(fields.getValue(a), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1.3f)
                .apply { rightMargin = dp(4f) })
            addView(fields.getValue(b), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f)
                .apply { leftMargin = dp(4f) })
        }
        form.addView(pair(Field.ID, Field.AMOUNT), LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(40f)))
        form.addView(pair(Field.NAME, Field.NOTE), LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(40f))
            .apply { topMargin = dp(8f) })
        problemText.apply {
            Glass.style(this, 12f, Glass.REGULAR, Glass.accentDanger)
            gravity = Gravity.CENTER
            maxLines = 1
            setTag(com.arpit.glyf.R.id.qa_id, "upi:problem")
        }
        form.addView(problemText, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(18f))
            .apply { topMargin = dp(4f) })
        // The phone's UPI apps, logo over name, up to four in a row; none: one line.
        val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
        if (apps.isEmpty()) {
            row.addView(TextView(context).apply {
                text = "No UPI app on this phone"
                Glass.style(this, 14f, Glass.REGULAR, Glass.textSecondary)
                gravity = Gravity.CENTER
                maxLines = 1
                setTag(com.arpit.glyf.R.id.qa_id, "upi:noapp")
            }, LinearLayout.LayoutParams(0, dp(50f), 1f))
        }
        for (app in apps) {
            row.addView(LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                background = Glass.card(context, fill = Glass.fillField, radius = 12f)
                contentDescription = app.label
                setTag(com.arpit.glyf.R.id.qa_id, "upi:app:${app.pkg}")
                setOnClickListener { pay(app) }
                addView(ImageView(context).apply {
                    setImageDrawable(iconOf(app))
                    scaleType = ImageView.ScaleType.FIT_CENTER
                }, LinearLayout.LayoutParams(dp(24f), dp(24f)))
                addView(TextView(context).apply {
                    text = app.label
                    Glass.style(this, 11f, Glass.SEMIBOLD, palette.ink)
                    gravity = Gravity.CENTER
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.END
                    setPadding(dp(4f), 0, dp(4f), 0)
                }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
                    .apply { topMargin = dp(2f) })
            }, LinearLayout.LayoutParams(0, dp(50f), 1f).apply { leftMargin = dp(3f); rightMargin = dp(3f) })
        }
        // Fewer than four: each keeps a quarter of the row, from the left.
        if (apps.isNotEmpty() && apps.size < 4) row.weightSum = 4f
        form.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
            .apply { topMargin = dp(2f) })
        addView(form, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // While a field takes the keys: that field alone, and Done.
        editRow.orientation = LinearLayout.HORIZONTAL
        editRow.gravity = Gravity.CENTER_VERTICAL
        editRow.setPadding(dp(10f), dp(6f), dp(6f), dp(6f))
        editRow.visibility = View.GONE
        editRow.addView(editField, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        editRow.addView(TextView(context).apply {
            text = "Done"
            Glass.style(this, 15f, Glass.SEMIBOLD, Glass.accentPrimary)
            gravity = Gravity.CENTER
            setPadding(dp(12f), 0, dp(8f), 0)
            setTag(com.arpit.glyf.R.id.qa_id, "upi:done")
            setOnClickListener { endStrip() }
        }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.MATCH_PARENT))
        addView(editRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        prefill?.let {
            values[Field.ID] = it.id
            values[Field.AMOUNT] = it.amount.removeSuffix(".00")
            values[Field.NAME] = it.name
            values[Field.NOTE] = it.note
        }
        render()
    }

    private fun begin(f: Field) {
        editing = f
        onTyping(true, f == Field.AMOUNT)
        render()
    }

    private fun pay(app: UpiLink.App) {
        val id = values.getValue(Field.ID).trim()
        if (!UpiLink.isValidId(id)) {
            problem = if (id.isEmpty()) "Add a UPI ID" else "A UPI ID looks like name@bank"
            render()
            return
        }
        onPay(app, id, UpiLink.uri(id, values.getValue(Field.NAME), values.getValue(Field.AMOUNT), values.getValue(Field.NOTE)))
    }

    private fun render() {
        for ((f, v) in fields) v.show(values.getValue(f))
        problemText.text = problem ?: ""
        val f = editing
        if (f != null) {
            editField.hint = f.placeholder
            editField.show(values.getValue(f))
        }
        editField.active = f != null
        editRow.visibility = if (f != null) View.VISIBLE else View.GONE
        form.visibility = if (f != null) View.GONE else View.VISIBLE
    }
}

/**
 * The Pay tool where UPI is offered: UPI | Crypto along the top, the chosen
 * side under it (UpiPanelView, or today's PayPanelView). Elsewhere Pay is
 * the crypto panel alone. The switch steps aside while a UPI field takes
 * the keys.
 */
@SuppressLint("ViewConstructor")
class PaySwitchView(
    ctx: Context,
    private val upiChosen: Boolean,
    private val onPick: (upi: Boolean) -> Unit,
) : LinearLayout(ctx) {

    private val bar = LinearLayout(ctx)
    private val content = FrameLayout(ctx)

    /** The UPI side, while it is shown (GlyfIME types into its fields). */
    var upi: UpiPanelView? = null
        private set

    private fun dp(v: Float) = (v * resources.displayMetrics.density).toInt()

    init {
        orientation = VERTICAL
        bar.orientation = HORIZONTAL
        bar.gravity = Gravity.CENTER
        val track = LinearLayout(ctx).apply {
            orientation = HORIZONTAL
            background = Glass.pill(Glass.fillSoft)
            setPadding(dp(2f), dp(2f), dp(2f), dp(2f))
        }
        for ((isUpi, title) in listOf(true to "UPI", false to "Crypto")) {
            val on = isUpi == upiChosen
            track.addView(TextView(ctx).apply {
                text = title
                Glass.style(this, 13f, if (on) Glass.SEMIBOLD else Glass.REGULAR,
                    if (on) Glass.textPrimary else Glass.textSecondary)
                gravity = Gravity.CENTER
                setPadding(dp(18f), 0, dp(18f), 0)
                if (on) background = Glass.pill(Glass.surfaceCard)
                setTag(com.arpit.glyf.R.id.qa_id, "pay:mode:${title.lowercase()}")
                setOnClickListener { if (!on) onPick(isUpi) }
            }, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT))
        }
        bar.addView(track, LayoutParams(LayoutParams.WRAP_CONTENT, dp(28f)))
        addView(bar, LayoutParams(LayoutParams.MATCH_PARENT, dp(BAR_DP)))
        addView(content, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
    }

    /** [view] under the switch. */
    fun show(view: View) {
        content.removeAllViews()
        upi = view as? UpiPanelView
        content.addView(view, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
    }

    /** The switch hides while a field takes the keys. */
    fun typing(on: Boolean) {
        bar.visibility = if (on) View.GONE else View.VISIBLE
    }

    companion object {
        const val BAR_DP = 36f
    }
}
