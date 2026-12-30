package dev.terhoeven.expopdfmarkup

import kotlin.math.abs
import kotlin.math.roundToInt

/** Dark pages recolour only what is displayed. The stored annotation set is unchanged. */
internal object DarkPageColors {
    const val PAPER = 0xFF181818.toInt()

    private val hex = Regex("#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})")

    /** The same conversion as the host app's darkPageAnnotationColor. */
    fun annotation(color: String): String {
        if (!hex.matches(color)) return color
        val converted = annotationPaint(color, true)
        val rgb = AnnotationSerializer.hexFromColor(converted)
        return if (color.length in listOf(5, 9)) rgb + "%02X".format(converted ushr 24) else rgb
    }

    fun annotationPaint(color: String, darkPages: Boolean): Int {
        if (!darkPages) return AnnotationSerializer.colorFromHex(color)
        val expanded = if (color.length in 4..5 && hex.matches(color)) {
            "#" + color.drop(1).map { "$it$it" }.joinToString("")
        } else {
            color
        }
        return lighten(AnnotationSerializer.colorFromHex(expanded))
    }

    /** Dark marks retain the colour's alpha as well as the tool and layer opacity. */
    fun markupAlpha(color: Int, alpha: Int, darkPages: Boolean): Int =
        if (darkPages) (color ushr 24) * alpha / 255 else alpha

    /** The packed Android colour has already been parsed, including named and CSS colours. */
    fun lighten(color: Int): Int {
        val red = (color ushr 16) and 255
        val green = (color ushr 8) and 255
        val blue = color and 255
        val low = minOf(red, green, blue)
        val high = maxOf(red, green, blue)
        val lightness = (high + low) / 2.0
        if (lightness >= 153) return color

        // Work in byte units. Keeping HSL hue and saturation scales the distance of
        // each channel from lightness by the ratio of the new and original chroma.
        val newLightness = 237.15 - 0.55 * lightness
        val scale = if (high == low) {
            0.0
        } else {
            2 * (255 - newLightness) / (255 - abs(2 * lightness - 255))
        }
        fun channel(value: Int): Int =
            (newLightness + (value - lightness) * scale + 1e-10).roundToInt().coerceIn(0, 255)
        return (color and 0xFF000000.toInt()) or (channel(red) shl 16) or
            (channel(green) shl 8) or channel(blue)
    }
}
