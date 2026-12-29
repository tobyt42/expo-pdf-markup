package dev.terhoeven.expopdfmarkup

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ViewPositionLayoutTest {
    private val continuous = ViewPositionLayout(
        width = 300f,
        height = 400f,
        contentWidth = 300f,
        contentHeight = 808f,
        pages = listOf(
            PagePositionLayout(0f, 0f, 800f, 0.5f),
            PagePositionLayout(0f, 408f, 800f, 0.5f)
        )
    )

    @Test
    fun showPointKeepsZoomAndExistingHorizontalPanWhenAlreadyVisible() {
        val target = continuous.showPoint(
            1,
            AnnotationPoint(200f, 700f),
            40f,
            ViewportTransform(50f, 0f, 2f)
        )
        assertEquals(ViewportTransform(50f, 876f, 2f), target)
    }

    @Test
    fun showPointPansOnlyFarEnoughToBringAnOffscreenPointIntoView() {
        val current = ViewportTransform(0f, 0f, 2f)
        assertEquals(
            ViewportTransform(200f, 350f, 2f),
            continuous.showPoint(0, AnnotationPoint(500f, 450f), 0f, current)
        )
        assertEquals(
            ViewportTransform(0f, 350f, 2f),
            continuous.showPoint(0, AnnotationPoint(0f, 450f), 0f, ViewportTransform(50f, 0f, 2f))
        )
    }

    @Test
    fun showPointClampsToTheEndOfTheDocument() {
        assertEquals(
            ViewportTransform(0f, 408f, 1f),
            continuous.showPoint(1, AnnotationPoint(100f, 0f), 10f, ViewportTransform(0f, 0f, 1f))
        )
    }

    @Test
    fun continuousPositionRoundTripsAfterZoomAndNavigation() {
        val original = ViewportTransform(60f, 805f, 2f)
        val position = continuous.getPosition(original)
        assertEquals(ViewPosition(0, AnnotationPoint(60f, -5f), 2f), position)
        val other = continuous.showPoint(0, AnnotationPoint(500f, 450f), 20f, original)
        assertEquals(ViewportTransform(200f, 330f, 2f), other)
        val json = JSONObject(JSONObject(position!!.toMap()).toString())
        val point = json.getJSONObject("point")
        val decoded = ViewPosition(
            json.getInt("page"),
            AnnotationPoint(point.getDouble("x").toFloat(), point.getDouble("y").toFloat()),
            json.getDouble("zoom").toFloat()
        )
        assertEquals(position, decoded)
        assertEquals(original, continuous.restorePosition(decoded, zoomRange = 1f..5f))
    }

    @Test
    fun bookPositionPreservesZoomAndAllowsTopLeftInTheMargin() {
        val book = ViewPositionLayout(
            width = 300f,
            height = 400f,
            contentWidth = 300f,
            contentHeight = 400f,
            pages = listOf(
                PagePositionLayout(0f, 50f, 600f, 0.5f),
                PagePositionLayout(50f, 0f, 800f, 0.5f)
            )
        )
        val original = ViewportTransform(20f, 40f, 2f)
        val position = book.getPosition(original, bookPage = 1)
        assertEquals(ViewPosition(1, AnnotationPoint(-80f, 760f), 2f), position)
        assertEquals(
            ViewportTransform(0f, 200f, 2f),
            book.showPoint(0, AnnotationPoint(0f, 460f), 40f, original)
        )
        assertEquals(original, book.restorePosition(position!!, zoomRange = 1f..5f))
    }

    @Test
    fun restorePositionUsesTheNewFitSizeAndClampsToTheNewDocumentEnd() {
        val resized = ViewPositionLayout(
            width = 450f,
            height = 1000f,
            contentWidth = 450f,
            contentHeight = 1208f,
            pages = listOf(
                PagePositionLayout(0f, 0f, 800f, 0.75f),
                PagePositionLayout(0f, 608f, 800f, 0.75f)
            )
        )
        val saved = ViewPosition(1, AnnotationPoint(200f, 600f), 2f)
        assertEquals(ViewportTransform(300f, 1416f, 2f), resized.restorePosition(saved, 1f..5f))
    }

    @Test
    fun emptyDocumentAndInvalidPagesCannotBeMovedToOrCaptured() {
        val empty = ViewPositionLayout(300f, 400f, 0f, 0f, emptyList())
        val initial = ViewportTransform(0f, 0f, 1f)
        val point = AnnotationPoint(0f, 0f)
        assertNull(empty.getPosition(initial))
        assertNull(empty.showPoint(0, point, 0f, initial))
        assertNull(continuous.showPoint(2, point, 0f, initial))
        assertNull(continuous.restorePosition(ViewPosition(-1, point, 1f), zoomRange = 1f..5f))
    }
}
