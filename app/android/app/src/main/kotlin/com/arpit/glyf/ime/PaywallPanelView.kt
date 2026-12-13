package com.arpit.glyf.ime

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.view.Gravity
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

/**
 * A paid tool opened on the free plan (Arpit, 2026-12-13: "move all
 * features to paid features now"): in place of the tool, over the keys, a
 * lock, "<Tool> is in Plus", what free keeps, and See plans (the app's
 * paywall) or Not now. The words are Entitlements'.
 */
@SuppressLint("ViewConstructor")
class PaywallPanelView(
    ctx: Context,
    palette: GlyfKeyboardView.KeyPalette,
    /** The locked tool or feature's id (Entitlements.name gives its name). */
    val lockedId: String,
    onPlans: () -> Unit,
    onNotNow: () -> Unit,
) : FrameLayout(ctx) {

    private fun dp(v: Float) = (v * resources.displayMetrics.density).toInt()

    init {
        setBackgroundColor(palette.board)
        setTag(com.arpit.glyf.R.id.qa_id, "paywall")
        val col = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(24f), 0, dp(24f), 0)
        }
        val badge = FrameLayout(ctx).apply { background = Glass.pill(Glass.fillField) }
        badge.addView(ToolIcon(ctx, "lock", Glass.textPrimary).apply {
            solid = true; weight = 1.7f; scale = 1.1f
        }, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        col.addView(badge, LinearLayout.LayoutParams(dp(44f), dp(44f)))
        col.addView(TextView(ctx).apply {
            text = Entitlements.paywallTitle(Entitlements.name(lockedId))
            Glass.style(this, 17f, Glass.SEMIBOLD, palette.ink)
            gravity = Gravity.CENTER
            maxLines = 1
            setTag(com.arpit.glyf.R.id.qa_id, "paywall:title")
        }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(12f)
        })
        col.addView(TextView(ctx).apply {
            text = Entitlements.PAYWALL_LINE
            Glass.style(this, 13f, Glass.REGULAR, palette.inkSoft)
            gravity = Gravity.CENTER
            maxLines = 2
        }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(6f)
        })
        val buttons = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
        buttons.addView(TextView(ctx).apply {
            text = "Not now"
            Glass.style(this, 15f, Glass.SEMIBOLD, palette.ink)
            gravity = Gravity.CENTER
            background = Glass.pill(Glass.fillField)
            setTag(com.arpit.glyf.R.id.qa_id, "paywall:notnow")
            setOnClickListener { onNotNow() }
        }, LinearLayout.LayoutParams(0, dp(42f), 1f).apply { rightMargin = dp(5f) })
        buttons.addView(TextView(ctx).apply {
            text = "See plans"
            Glass.style(this, 15f, Glass.SEMIBOLD, Color.WHITE)
            gravity = Gravity.CENTER
            background = Glass.pill(Glass.accentPrimary)
            setTag(com.arpit.glyf.R.id.qa_id, "paywall:plans")
            setOnClickListener { onPlans() }
        }, LinearLayout.LayoutParams(0, dp(42f), 1f).apply { leftMargin = dp(5f) })
        col.addView(buttons, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(18f) })
        addView(col, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
    }
}
