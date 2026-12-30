package dev.terhoeven.expopdfmarkup

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.MotionEvent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class DarkPagesViewTest {
    @Test
    fun switchingKeepsThePositionAndToolAndDrawingEmitsOriginalColorsInBothModes() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.runOnMainSync {
            for (bookMode in listOf(false, true)) {
                val context = instrumentation.targetContext
                val file = File.createTempFile("dark-pages", ".pdf", context.cacheDir)
                val document = PdfDocument()
                try {
                    for (i in 0..2) {
                        val page = document.startPage(
                            PdfDocument.PageInfo.Builder(300, 400, i).create()
                        )
                        document.finishPage(page)
                    }
                    file.outputStream().use(document::writeTo)
                } finally {
                    document.close()
                }
                PdfRenderer(
                    ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                ).use { renderer ->
                    val pageEvents = mutableListOf<Int>()
                    val changes = mutableListOf<String>()
                    val view = ContinuousPdfView(context).apply {
                        layout(0, 0, 300, 400)
                        isBookMode = bookMode
                        onPageChangeListener = { page, _, _, _ -> pageEvents.add(page) }
                        onAnnotationsChangedListener = { changes.add(it) }
                        loadPages(renderer, 300, 400)
                        annotationMode = "ink"
                        annotationColor = "#4A126A"
                        loadAnnotations(
                            """{"version":1,"annotations":[{"id":"existing","type":"ink","page":1,"color":"#000000","paths":[[{"x":20,"y":300},{"x":150,"y":300}]]}]}"""
                        )
                    }
                    view.restorePosition(ViewPosition(1, AnnotationPoint(40f, 340f), 2f), false) {
                        assertTrue(it)
                    }
                    val position = view.getPosition()
                    val scroll = view.captureScrollState()
                    pageEvents.clear()
                    val secondView = ContinuousPdfView(context)
                    assertFalse(view.darkPages)
                    view.darkPages = true
                    assertFalse(secondView.darkPages)
                    render(view)
                    assertTrue(view.darkPages)
                    assertEquals(position, view.getPosition())
                    assertEquals(scroll, view.captureScrollState())
                    assertEquals(bookMode, view.isBookMode)
                    assertEquals("ink", view.annotationMode)
                    assertTrue(pageEvents.isEmpty())
                    assertTrue(changes.isEmpty())

                    val down = SystemClock.uptimeMillis()
                    touch(view, down, MotionEvent.ACTION_DOWN, 60f, 60f)
                    touch(view, down, MotionEvent.ACTION_MOVE, 100f, 100f)
                    render(view) // Draw the live preview before completing the stroke.
                    touch(view, down, MotionEvent.ACTION_UP, 100f, 100f)
                    val annotations = requireNotNull(
                        AnnotationSerializer.deserialize(changes.single())
                    ).annotations
                    assertEquals(listOf("#000000", "#4A126A"), annotations.map { it.color })
                    assertEquals("ink", annotations.last().type)
                    assertEquals(1, annotations.last().page)
                    render(view)
                    view.darkPages = false
                    render(view)
                    assertEquals(1, changes.size)
                    assertTrue(pageEvents.isEmpty())
                    assertEquals(position, view.getPosition())
                    assertEquals(scroll, view.captureScrollState())
                    view.recycle()
                }
                file.delete()
            }
        }
    }

    private fun render(view: ContinuousPdfView) {
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(bitmap))
        bitmap.recycle()
    }

    private fun touch(view: ContinuousPdfView, down: Long, action: Int, x: Float, y: Float) {
        val event = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, x, y, 0)
        try {
            view.onTouchEvent(event)
        } finally {
            event.recycle()
        }
    }
}
