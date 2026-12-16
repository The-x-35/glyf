package com.arpit.glyf.ime

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.Drawable

/**
 * The apps Search looks in, drawn with their own marks (iOS twin: AppLogos,
 * 16 Dec, "why don't you have the logos of YouTube, Google Search, Google
 * Maps correctly"). Drawn in code on a 48-unit grid, so they stay sharp at
 * every size and the keyboard carries no other company's image files.
 */
enum class AppLogo { GOOGLE, YOUTUBE, SHORTS, MAPS, CONTACTS;

    /** The mark as a drawable [sizePx] square, in its own colours. */
    fun drawable(sizePx: Int): Drawable = AppLogos.Mark(this, sizePx)
}

object AppLogos {

    const val GOOGLE_RED = 0xEA4335
    const val GOOGLE_BLUE = 0x4285F4
    const val GOOGLE_YELLOW = 0xFBBC05
    const val GOOGLE_GREEN = 0x34A853
    const val YOUTUBE_RED = 0xFF0000
    const val MAPS_YELLOW = 0xFBBC04

    /** Google's G: four paths, each in its colour (the 48-unit SVG). */
    val GOOGLE_PARTS = listOf(
        GOOGLE_RED to "M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z",
        GOOGLE_BLUE to "M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z",
        GOOGLE_YELLOW to "M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z",
        GOOGLE_GREEN to "M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z",
    )

    private fun opaque(rgb: Int) = Color.rgb((rgb shr 16) and 0xFF, (rgb shr 8) and 0xFF, rgb and 0xFF)

    /** Draws [logo] filling a [size] px square at the canvas origin. */
    fun draw(c: Canvas, logo: AppLogo, size: Float) {
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        c.save()
        c.scale(size / 48f, size / 48f)
        when (logo) {
            AppLogo.GOOGLE -> for ((rgb, d) in GOOGLE_PARTS) {
                p.color = opaque(rgb)
                c.drawPath(SvgPath.path(d), p)
            }
            AppLogo.YOUTUBE -> {
                // The play button is 48 × 34, its corners about a fifth of its height.
                p.color = opaque(YOUTUBE_RED)
                c.drawRoundRect(RectF(0f, 7f, 48f, 41f), 9.5f, 9.5f, p)
                p.color = Color.WHITE
                c.drawPath(triangle(19.2f, 16.8f, 19.2f, 31.2f, 31.7f, 24f), p)
            }
            AppLogo.SHORTS -> {
                // Shorts' folded play shape: a rounded bar on a slant.
                c.save()
                c.rotate(-0.42f * 180f / Math.PI.toFloat(), 24f, 24f)
                p.color = opaque(YOUTUBE_RED)
                c.drawRoundRect(RectF(11f, 4f, 37f, 44f), 13f, 13f, p)
                c.restore()
                p.color = Color.WHITE
                c.drawPath(triangle(20f, 17f, 20f, 31f, 31.5f, 24f), p)
            }
            AppLogo.MAPS -> {
                // The pin: a circle drawn down to a point, in bands running
                // up to the right, as on the app's icon.
                val cx = 24f; val cy = 17f; val r = 15f
                val a0 = Math.PI * 0.20
                val pin = Path().apply {
                    // From 0.80π round over the top to 0.20π (y down: the
                    // arc runs through 1.5π, the top).
                    arcTo(RectF(cx - r, cy - r, cx + r, cy + r), 144f, 252f)
                    quadTo(32f, 34f, 24f, 46f)
                    quadTo(16f, 34f, (cx - r * Math.cos(a0)).toFloat(), (cy + r * Math.sin(a0)).toFloat())
                    close()
                }
                c.save()
                c.clipPath(pin)
                fun band(rgb: Int, vararg pts: Float) {
                    p.color = opaque(rgb)
                    val path = Path()
                    path.moveTo(pts[0], pts[1])
                    var i = 2
                    while (i < pts.size) { path.lineTo(pts[i], pts[i + 1]); i += 2 }
                    path.close()
                    c.drawPath(path, p)
                }
                band(GOOGLE_GREEN, -4f, 50f, 52f, 50f, 52f, 30f, -4f, 40f)
                band(MAPS_YELLOW, -4f, 40f, 52f, 30f, 52f, 18f, -4f, 30f)
                band(GOOGLE_BLUE, -4f, 30f, 26f, 24f, 18f, -4f, -4f, -4f)
                band(GOOGLE_RED, 18f, -4f, 26f, 24f, 52f, 18f, 52f, -4f)
                c.restore()
                p.color = Color.WHITE
                c.drawCircle(cx, cy, 5.6f, p)
            }
            AppLogo.CONTACTS -> {
                c.save()
                c.clipPath(Path().apply { addCircle(24f, 24f, 22f, Path.Direction.CW) })
                p.shader = LinearGradient(24f, 2f, 24f, 46f, opaque(0xA7ADB8), opaque(0x858B96), Shader.TileMode.CLAMP)
                c.drawRect(2f, 2f, 46f, 46f, p)
                p.shader = null
                p.color = Color.WHITE
                c.drawOval(RectF(16f, 10f, 32f, 26f), p)
                c.drawOval(RectF(8f, 29f, 40f, 55f), p)
                c.restore()
            }
        }
        c.restore()
    }

    private fun triangle(x1: Float, y1: Float, x2: Float, y2: Float, x3: Float, y3: Float) = Path().apply {
        moveTo(x1, y1); lineTo(x2, y2); lineTo(x3, y3); close()
    }

    internal class Mark(private val logo: AppLogo, private val size: Int) : Drawable() {
        override fun draw(canvas: Canvas) {
            canvas.save()
            canvas.translate(bounds.left.toFloat(), bounds.top.toFloat())
            AppLogos.draw(canvas, logo, minOf(bounds.width(), bounds.height()).toFloat().takeIf { it > 0 } ?: size.toFloat())
            canvas.restore()
        }
        override fun getIntrinsicWidth() = size
        override fun getIntrinsicHeight() = size
        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(colorFilter: android.graphics.ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity() = PixelFormat.TRANSLUCENT
    }
}
