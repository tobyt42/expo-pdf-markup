package dev.terhoeven.expopdfmarkup

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AnnotationLayersTest {
    private val emitted = mutableListOf<String>()
    private val layers = AnnotationLayers({ emitted.add(it) }, {})

    private val editable = AnnotationModel(
        id = "shared",
        type = "highlight",
        page = 0,
        color = "#FF0000",
        bounds = AnnotationBounds(10f, 20f, 30f, 40f)
    )
    private val readOnly = editable.copy(color = "#0000FF")
    private val drawn = AnnotationModel(
        id = "drawn",
        type = "ink",
        page = 0,
        color = "#FF0000",
        paths = listOf(listOf(AnnotationPoint(10f, 100f), AnnotationPoint(90f, 120f)))
    )

    @Test
    fun drawingWritesOnlyTheEditableSetEvenWhenIdsAreShared() {
        layers.loadEditable(json(editable))
        layers.loadReadOnly(json(readOnly))
        assertTrue(emitted.isEmpty())

        layers.add(drawn)

        assertEquals(listOf(editable, drawn), lastEmitted())
        assertEquals(listOf(readOnly), layers.readOnly)
    }

    @Test
    fun erasingIgnoresReadOnlyMarksAndWritesOnlyEditableChanges() {
        val readOnlyElsewhere = readOnly.copy(bounds = AnnotationBounds(100f, 20f, 30f, 40f))
        layers.loadEditable(json(editable, drawn))
        layers.loadReadOnly(json(readOnly, readOnlyElsewhere))

        layers.eraseAt(AnnotationPoint(110f, 30f), 0)
        assertTrue(emitted.isEmpty())

        layers.eraseAt(AnnotationPoint(20f, 30f), 0)
        assertEquals(1, emitted.size)
        assertEquals(listOf(drawn), lastEmitted())
        assertEquals(listOf(readOnly, readOnlyElsewhere), layers.readOnly)
    }

    @Test
    fun movingIgnoresReadOnlyMarksAndKeepsTheEditableMoveDuringReadOnlyUpdates() {
        val readOnlyElsewhere = readOnly.copy(bounds = AnnotationBounds(100f, 20f, 30f, 40f))
        layers.loadEditable(json(editable))
        layers.loadReadOnly(json(readOnly, readOnlyElsewhere))

        layers.beginMove(AnnotationPoint(110f, 30f), 0)
        layers.previewMove(AnnotationPoint(140f, 60f), 400f, 400f)
        layers.finishMove()
        assertTrue(emitted.isEmpty())

        layers.beginMove(AnnotationPoint(20f, 30f), 0)
        layers.previewMove(AnnotationPoint(40f, 50f), 400f, 400f)
        layers.loadReadOnly(json(readOnlyElsewhere))
        assertTrue(emitted.isEmpty())
        val moved = editable.copy(bounds = AnnotationBounds(30f, 40f, 30f, 40f))
        assertEquals(listOf(moved), layers.renderedEditable)
        layers.finishMove()
        assertEquals(1, emitted.size)
        assertEquals(listOf(moved), lastEmitted())
        assertEquals(listOf(readOnlyElsewhere), layers.readOnly)
    }

    @Test
    fun textToolsCreateOverReadOnlyTextAndEditAnEditableTextWithTheSameId() {
        val editableText = editable.copy(type = "freeText", contents = "Edit me")
        val readOnlyText = editableText.copy(contents = "Leave me")
        val readOnlyElsewhere = readOnlyText.copy(bounds = AnnotationBounds(100f, 20f, 30f, 40f))
        layers.loadEditable(json(editableText))
        layers.loadReadOnly(json(readOnlyText, readOnlyElsewhere))

        assertNull(layers.textTarget(AnnotationPoint(110f, 30f), 0))
        val created = readOnlyElsewhere.copy(id = "created", contents = "New text")
        layers.add(created)
        assertEquals(listOf(editableText, created), lastEmitted())

        assertEquals(created, layers.textTarget(AnnotationPoint(110f, 30f), 0))
        val target = layers.textTarget(AnnotationPoint(20f, 30f), 0)
        assertEquals(editableText, target)
        layers.updateText(target!!.id) { it.copy(contents = "Edited") }
        assertEquals(listOf(editableText.copy(contents = "Edited"), created), lastEmitted())
        assertEquals(listOf(readOnlyText, readOnlyElsewhere), layers.readOnly)
    }

    @Test
    fun readOnlyOpacityDefaultsToOneAndClampsWithoutWriting() {
        layers.loadEditable(json(editable))
        layers.loadReadOnly(json(readOnly))
        assertEquals(1f, layers.readOnlyOpacity)
        layers.setReadOnlyOpacity(0.25)
        assertEquals(0.25f, layers.readOnlyOpacity)
        layers.setReadOnlyOpacity(-2.0)
        assertEquals(0f, layers.readOnlyOpacity)
        layers.setReadOnlyOpacity(2.0)
        assertEquals(1f, layers.readOnlyOpacity)
        layers.setReadOnlyOpacity(0.25)
        layers.setReadOnlyOpacity(null)
        assertEquals(1f, layers.readOnlyOpacity)
        assertTrue(emitted.isEmpty())
        assertEquals(listOf(editable), layers.editable)
        assertEquals(listOf(readOnly), layers.readOnly)
    }

    @Test
    fun swappingSetsChangesWhichMarksAreEditableWithoutWriting() {
        layers.loadEditable(json(editable))
        layers.loadReadOnly(json(readOnly))

        layers.loadEditable(json(readOnly))
        layers.loadReadOnly(json(editable))
        assertTrue(emitted.isEmpty())
        assertEquals(listOf(readOnly), layers.renderedEditable)
        assertEquals(listOf(editable), layers.readOnly)

        layers.add(drawn)
        assertEquals(listOf(readOnly, drawn), lastEmitted())
    }

    @Test
    fun readOnlyLoadingKeepsDuplicateIdsAndClearsUnreadableOrMissingSets() {
        layers.loadEditable(json(editable))
        val readOnlyInk = """
            {"version":1,"annotations":[
                {"id":"shared","type":"ink","page":0,"color":"#FF0000","paths":[[[20,30],{"x":40,"y":50}]]},
                {"id":"shared","type":"ink","page":0,"color":"#0000FF","paths":[[[60,70],[80,90]]]}
            ]}
        """.trimIndent()
        for (cleared in listOf("{unreadable", "", null)) {
            layers.loadReadOnly(readOnlyInk)
            assertEquals(listOf("shared", "shared"), layers.readOnly.map { it.id })
            assertEquals(listOf("#FF0000", "#0000FF"), layers.readOnly.map { it.color })
            assertEquals(
                listOf(AnnotationPoint(20f, 30f), AnnotationPoint(40f, 50f)),
                layers.readOnly.first().paths!!.single()
            )
            layers.loadReadOnly(cleared)
            assertTrue(layers.readOnly.isEmpty())
            assertEquals(listOf(editable), layers.editable)
        }
        assertTrue(emitted.isEmpty())
    }

    @Test
    fun malformedReadOnlyHexColorsClearTheLayerWithoutChangingEditableAnnotations() {
        layers.loadEditable(json(editable))
        for (invalidColor in listOf("#GG0000", "#000000GG")) {
            layers.loadReadOnly(json(readOnly))
            assertEquals(listOf(readOnly), layers.readOnly)

            layers.loadReadOnly(json(readOnly, readOnly.copy(color = invalidColor)))
            assertTrue(layers.readOnly.isEmpty())
            assertEquals(listOf(editable), layers.editable)
            assertTrue(emitted.isEmpty())
        }
    }

    private fun json(vararg annotations: AnnotationModel): String =
        AnnotationSerializer.serialize(AnnotationsData(annotations = annotations.toList()))

    private fun lastEmitted(): List<AnnotationModel> =
        AnnotationSerializer.deserialize(emitted.last())!!.annotations
}
