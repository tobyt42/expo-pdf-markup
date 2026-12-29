package dev.terhoeven.expopdfmarkup

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MarkerLayerTest {
    @Test
    fun smallestZoomAndOverlapsUseNearestInteractiveMarkerBeforeOtherTools() {
        val first = marker("first", x = 20f)
        val second = marker("second", x = 35f)
        val inert = marker("inert", x = 30f).copy(pressable = false)
        val items = listOf(first, second, inert).map {
            MarkerPlacement(it, AnnotationPoint(it.point.x, 40f), 0.1f, null)
        }
        assertEquals(first, hitMarker(items, AnnotationPoint(10f, 60f), 1f)?.marker)
        assertEquals(second, hitMarker(items, AnnotationPoint(31f, 40f), 1f)?.marker)
        assertNull(hitMarker(items, AnnotationPoint(10f, 65f), 1f))
        assertNull(hitMarker(listOf(items.last()), AnnotationPoint(30f, 40f), 1f))
    }

    @Test
    fun aLabelIsPartOfTheInteractiveArea() {
        val marker = marker("label", 20f)
        val placement = MarkerPlacement(
            marker,
            AnnotationPoint(20f, 40f),
            1f,
            AnnotationBounds(40f, 35f, 100f, 10f)
        )
        assertEquals(marker, hitMarker(listOf(placement), AnnotationPoint(110f, 40f), 1f)?.marker)
    }

    @Test
    fun pressingWinsOverToolAndOrdinaryDragsPassThrough() {
        val layer = MarkerLayer()
        layer.load(pressableJson)
        val marker = layer.markers(1).single()
        layer.begin(marker, AnnotationPoint(20f, 40f))
        assertEquals(MarkerGestureResult.Pressed("press"), layer.finish())
        layer.begin(marker, AnnotationPoint(20f, 40f))
        assertEquals(
            MarkerDragAction.PASS_THROUGH,
            layer.drag(AnnotationPoint(50f, 40f), true, 100f, 100f)
        )
        assertNull(layer.finish())
        assertEquals(marker, layer.markers(1).single())
    }

    @Test
    fun movableOnlyMarkerPassesThroughStationaryTouchButClaimsDrag() {
        val layer = MarkerLayer()
        layer.load(
            pressableJson.replace("\"pressable\":true", "\"pressable\":false,\"movable\":true")
        )
        val marker = layer.markers(1).single()
        layer.begin(marker, marker.point)
        assertEquals(MarkerGestureResult.PassThrough, layer.finish())
        layer.begin(marker, marker.point)
        assertEquals(
            MarkerDragAction.MOVING,
            layer.drag(AnnotationPoint(50f, 60f), true, 100f, 100f)
        )
        assertEquals(
            MarkerGestureResult.Moved("press", 0, AnnotationPoint(50f, 60f)),
            layer.finish()
        )
    }

    @Test
    fun movingKeepsFingerOffsetClampsToPageAndOnlyCommitsOnRelease() {
        val layer = MarkerLayer()
        layer.load(
            pressableJson.replace("\"pressable\":true", "\"pressable\":true,\"movable\":true")
        )
        val marker = layer.markers(1).single()
        layer.begin(marker, AnnotationPoint(22f, 45f))
        assertEquals(
            MarkerDragAction.MOVING,
            layer.drag(AnnotationPoint(50f, 150f), true, 100f, 100f)
        )
        val moved = AnnotationPoint(48f, 100f)
        assertEquals(moved, layer.markers(1).single().point)
        layer.cancel()
        assertEquals(marker, layer.markers(1).single())
        assertNull(layer.finish())

        layer.begin(marker, AnnotationPoint(22f, 45f))
        layer.drag(AnnotationPoint(50f, 150f), true, 100f, 100f)
        assertEquals(MarkerGestureResult.Moved("press", 0, moved), layer.finish())
        assertEquals(moved, layer.markers(1).single().point)
        assertNull(layer.finish())
        layer.reset()
        assertEquals(marker, layer.markers(1).single())
    }

    @Test
    fun inertMarkersLeaveTheEditableAnnotationAvailableToEraseAndMove() {
        val layer = MarkerLayer()
        layer.load(pressableJson.replace("\"pressable\":true", "\"pressable\":false"))
        val marker = layer.markers(1).single()
        val placement = MarkerPlacement(marker, marker.point, 1f, null)
        assertNull(hitMarker(listOf(placement), marker.point, 1f))
        val changes = mutableListOf<String>()
        val annotations = AnnotationLayers({ changes.add(it) }, {})
        val annotation = AnnotationModel(
            "annotation",
            "highlight",
            0,
            "#ff0000",
            bounds = AnnotationBounds(10f, 20f, 40f, 40f)
        )
        annotations.loadEditable(
            AnnotationSerializer.serialize(AnnotationsData(annotations = listOf(annotation)))
        )
        annotations.beginMove(marker.point, 0)
        annotations.previewMove(AnnotationPoint(40f, 50f), 100f, 100f)
        annotations.finishMove()
        val moved = annotation.copy(bounds = AnnotationBounds(30f, 30f, 40f, 40f))
        assertEquals(listOf(moved), AnnotationSerializer.deserialize(changes.single())?.annotations)
        assertEquals(marker, layer.markers(1).single())
        annotations.eraseAt(AnnotationPoint(40f, 50f), 0)
        assertEquals(
            emptyList<AnnotationModel>(),
            AnnotationSerializer.deserialize(changes.last())?.annotations
        )
        assertEquals(marker, layer.markers(1).single())
    }

    private val pressableJson = """{"version":1,"markers":[
        {"id":"press","page":0,"point":{"x":20,"y":40},"color":"black","pressable":true}
    ]}"""

    private fun marker(id: String, x: Float) = Marker(
        id,
        0,
        AnnotationPoint(x, 40f),
        "#008000",
        pressable = true
    )

    @Test
    fun unreadableInputClearsAndMalformedEntriesDoNotHideValidMarkers() {
        val layer = MarkerLayer()
        layer.load(
            """{"version":1,"markers":[
                {"id":"a","page":0,"point":{"x":30,"y":40},"color":"#ff0000"},
                {"id":"bad","page":0,"point":{"x":1},"color":"#ff0000"},
                null,
                {"id":"a","page":1,"point":{"x":50,"y":60},"color":"#ffffff"},
                {"id":"future","page":4,"point":{"x":5,"y":6},"color":"blue"}
            ]}"""
        )
        assertEquals(listOf("a"), layer.markers(2).map { it.id })
        assertEquals(AnnotationPoint(50f, 60f), layer.markers(2).single().point)
        assertEquals(listOf("a", "future"), layer.markers(5).map { it.id })
        layer.load("not JSON")
        assertTrue(layer.markers(5).isEmpty())
    }
}
