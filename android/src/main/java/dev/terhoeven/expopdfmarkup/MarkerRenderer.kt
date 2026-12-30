package dev.terhoeven.expopdfmarkup

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.text.TextPaint
import android.text.TextUtils
import kotlin.math.pow
import kotlin.math.roundToInt

/** Vector marks are drawn in view space at the current page scale. */
internal class MarkerRenderer {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val labelPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
    }

    fun place(
        marker: Marker,
        center: AnnotationPoint,
        scale: Float,
        page: AnnotationBounds
    ): MarkerPlacement {
        val blank = MarkerPlacement(marker, center, scale, null)
        val label = marker.label?.takeIf { it.isNotBlank() } ?: return blank
        val size = marker.size * scale
        val gap = size * 0.15f
        val leftRoom = center.x - size / 2f - gap - page.x
        val rightRoom = page.x + page.width - center.x - size / 2f - gap
        val right = rightRoom >= leftRoom
        val room = maxOf(leftRoom, rightRoom)
        labelPaint.textSize = size * 0.42f
        val padding = 2f * scale
        val labelHeight = minOf(page.height, labelPaint.textSize * 1.5f)
        if (room <= 2 * padding || size <= 0f || labelHeight <= 0f) return blank
        val clipped = TextUtils.ellipsize(
            label,
            labelPaint,
            room - 2 * padding,
            TextUtils.TruncateAt.END
        ).toString()
        if (clipped.isEmpty()) return blank
        val labelWidth = labelPaint.measureText(clipped) + 2 * padding
        val labelX = if (right) {
            center.x + size / 2f + gap
        } else {
            center.x - size / 2f - gap -
                labelWidth
        }
        val labelY = (center.y - labelHeight / 2f).coerceIn(
            page.y,
            page.y + page.height - labelHeight
        )
        return blank.copy(
            labelBounds = AnnotationBounds(labelX, labelY, labelWidth, labelHeight),
            labelText = clipped
        )
    }

    fun draw(canvas: Canvas, placement: MarkerPlacement, pulse: Float?, darkPages: Boolean) {
        val marker = placement.marker
        val radius = placement.radius
        if (radius <= 0f || radius.isInfinite()) return
        val originalColor = markerColor(marker.color)
        val color = if (darkPages) DarkPageColors.lighten(originalColor) else originalColor
        val paper = if (darkPages) DarkPageColors.PAPER else Color.WHITE
        val ink = if (marker.outlined) color else contrastingInk(color)
        val (x, y) = placement.center
        val outline = maxOf(1f, 2f * placement.scale)
        canvas.save()
        if (marker.opacity < 1f) canvas.saveLayerAlpha(null, (marker.opacity * 255).roundToInt())

        paint.style = Paint.Style.FILL
        paint.color = if (marker.outlined) paper else color
        canvas.drawCircle(x, y, radius, paint)
        if (marker.outlined) {
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = outline
            paint.color = color
            canvas.drawCircle(x, y, maxOf(0f, radius - outline / 2f), paint)
        }
        if (marker.selected || pulse != null) {
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = outline * (if (pulse == null) 1f else 2f)
            paint.color = color
            canvas.drawCircle(x, y, radius + outline * (2f + (pulse ?: 0f) * 2f), paint)
        }

        drawGlyph(canvas, placement, ink)
        val label = placement.labelText
        val bounds = placement.labelBounds
        if (label != null && bounds != null) {
            labelPaint.textSize = marker.size * placement.scale * 0.42f
            paint.color = paper
            paint.style = Paint.Style.FILL
            val corner = 2 * placement.scale
            canvas.drawRoundRect(
                bounds.x,
                bounds.y,
                bounds.x + bounds.width,
                bounds.y + bounds.height,
                corner,
                corner,
                paint
            )
            labelPaint.style = Paint.Style.FILL
            labelPaint.color = color
            labelPaint.textAlign = Paint.Align.CENTER
            val baseline =
                bounds.y + bounds.height / 2f - (labelPaint.ascent() + labelPaint.descent()) / 2f
            canvas.drawText(label, bounds.x + bounds.width / 2f, baseline, labelPaint)
        }
        if (marker.opacity < 1f) canvas.restore()
        canvas.restore()
    }

    private fun drawGlyph(canvas: Canvas, placement: MarkerPlacement, ink: Int) {
        val marker = placement.marker
        val (x, y) = placement.center
        val r = placement.radius
        paint.color = ink
        paint.strokeCap = Paint.Cap.ROUND
        paint.strokeJoin = Paint.Join.ROUND
        paint.strokeWidth = r * 0.16f
        paint.style = Paint.Style.STROKE
        when (marker.icon) {
            "arrow-back", "arrow-forward" -> {
                val sign = if (marker.icon == "arrow-back") -1f else 1f
                val tip = x + sign * r * 0.50f
                val base = x - sign * r * 0.50f
                canvas.drawLine(base, y, tip, y, paint)
                canvas.drawPath(
                    Path().apply {
                        moveTo(x + sign * r * 0.06f, y - r * 0.44f)
                        lineTo(tip, y)
                        lineTo(x + sign * r * 0.06f, y + r * 0.44f)
                    },
                    paint
                )
            }

            "flag" -> {
                val pole = x - r * 0.36f
                canvas.drawPath(
                    Path().apply {
                        moveTo(pole, y + r * 0.52f)
                        lineTo(pole, y - r * 0.52f)
                        lineTo(x + r * 0.46f, y - r * 0.52f)
                        lineTo(x + r * 0.24f, y - r * 0.14f)
                        lineTo(x + r * 0.46f, y + r * 0.22f)
                        lineTo(pole, y + r * 0.22f)
                    },
                    paint
                )
            }

            else -> {
                val text = marker.text ?: return
                paint.style = Paint.Style.FILL
                paint.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                paint.textAlign = Paint.Align.CENTER
                paint.textSize = r * if (text.codePointCount(0, text.length) > 2) 0.64f else 0.90f
                val textWidth = paint.measureText(text)
                if (textWidth > r * 1.55f) paint.textSize *= r * 1.55f / textWidth
                canvas.drawText(text, x, y - (paint.ascent() + paint.descent()) / 2f, paint)
            }
        }
    }

    private fun markerColor(color: String): Int = runCatching {
        // CSS eight-digit hex uses alpha last, unlike Android's parseColor.
        if (color.startsWith("#") && color.length == 9) {
            AnnotationSerializer.colorFromHex(color)
        } else if (color.startsWith("#") && color.length in 4..5) {
            AnnotationSerializer.colorFromHex("#" + color.drop(1).map { "$it$it" }.joinToString(""))
        } else {
            parseColorString(color) ?: Color.BLACK
        }
    }.getOrDefault(Color.BLACK)

    private fun contrastingInk(color: Int): Int {
        fun linear(value: Int): Double {
            val channel = value / 255.0
            return if (channel <= 0.04045) channel / 12.92 else ((channel + 0.055) / 1.055).pow(2.4)
        }
        val luminance = 0.2126 * linear(Color.red(color)) + 0.7152 * linear(Color.green(color)) +
            0.0722 * linear(Color.blue(color))
        return if (luminance >= 0.179) Color.BLACK else Color.WHITE
    }
}
