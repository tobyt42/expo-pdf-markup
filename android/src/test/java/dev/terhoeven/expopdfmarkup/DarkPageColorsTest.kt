package dev.terhoeven.expopdfmarkup

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Test

class DarkPageColorsTest {
    @Test
    fun annotationColorsMatchTheSharedFixture() {
        val fixture =
            JSONArray(requireNotNull(javaClass.getResource("/dark-page-colours.json")).readText())
        for (i in 0 until fixture.length()) {
            val entry = fixture.getJSONObject(i)
            val input = entry.getString("input")
            val expected = entry.getString("expected")
            assertEquals(input, expected, DarkPageColors.annotation(input))
            if (expected.startsWith("#") && expected.length in listOf(7, 9)) {
                assertEquals(
                    input,
                    AnnotationSerializer.colorFromHex(expected),
                    DarkPageColors.annotationPaint(input, true)
                )
            }
        }
    }

    @Test
    fun legacyAnnotationColorAndParsedMarkerColorAreLightenedWithoutChangingAlpha() {
        assertEquals(0x804A126A.toInt(), DarkPageColors.annotationPaint("4A126A80", false))
        assertEquals(0x80D5A6F0.toInt(), DarkPageColors.annotationPaint("4A126A80", true))
        assertEquals(0x7FD5A6F0, DarkPageColors.lighten(0x7F4A126A))
    }

    @Test
    fun darkAreaMarkupCombinesSourceAlphaWithTheToolOpacity() {
        val color = DarkPageColors.annotationPaint("#4A126A80", true)
        assertEquals(63, DarkPageColors.markupAlpha(color, 127, true))
        assertEquals(40, DarkPageColors.markupAlpha(color, 80, true))
        assertEquals(128, DarkPageColors.markupAlpha(color, 255, true))
        assertEquals(127, DarkPageColors.markupAlpha(color, 127, false))
        assertEquals(255, DarkPageColors.markupAlpha(color, 255, false))
    }
}
