package dev.terhoeven.expopdfmarkup

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PagePressTrackerTest {
    private val point = PagePress(2, AnnotationPoint(80f, 120f))

    @Test
    fun confirmedSingleTapReportsThePagePointOnce() {
        val tracker = PagePressTracker()
        tracker.begin(1L, "none")
        tracker.singleTapUp(1L, point)
        assertEquals(point, tracker.confirm(1L))
        assertNull(tracker.confirm(1L))
    }

    @Test
    fun activeToolsSuppressPressesUntilReaderReturnsToNone() {
        val tracker = PagePressTracker()
        for (tool in listOf("ink", "text", "highlight", "underline", "stamp", "eraser", "move")) {
            tracker.begin(1L, tool)
            tracker.singleTapUp(1L, point)
            assertNull(tracker.confirm(1L))
        }
        tracker.begin(2L, "none")
        tracker.singleTapUp(2L, point)
        assertEquals(point, tracker.confirm(2L))
    }

    @Test
    fun cancelledGestureCannotReportEvenIfItReleasesLikeATap() {
        val tracker = PagePressTracker()
        // A drag, long press, pinch or interrupted gesture cancels on the view's gesture callbacks.
        tracker.begin(1L, "none")
        tracker.cancel()
        tracker.singleTapUp(1L, point)
        assertNull(tracker.confirm(1L))
        tracker.begin(2L, "none")
        tracker.singleTapUp(2L, point)
        assertEquals(point, tracker.confirm(2L))
    }

    @Test
    fun doubleTapCancelsPendingPressAndDoesNotReportSecondTap() {
        val tracker = PagePressTracker()
        tracker.begin(1L, "none")
        tracker.singleTapUp(1L, point)
        // GestureDetector calls onDoubleTap before onDown for the second tap, then
        // only onDoubleTapEvent for the second release.
        tracker.cancel()
        assertNull(tracker.begin(2L, "none"))
        assertNull(tracker.confirm(1L))
        assertNull(tracker.confirm(2L))
        tracker.begin(3L, "none")
        tracker.singleTapUp(3L, point)
        assertEquals(point, tracker.confirm(3L))
    }

    @Test
    fun distinctRapidTapsBothReportEvenIfFirstConfirmationIsDiscarded() {
        val tracker = PagePressTracker()
        tracker.begin(1L, "none")
        tracker.singleTapUp(1L, point)
        // For a new down that isn't a double tap, Android removes its first pending
        // confirmation message and calls onDown without onDoubleTap.
        assertEquals(point, tracker.begin(2L, "none"))
        assertNull(tracker.confirm(1L))
        val secondPress = PagePress(2, AnnotationPoint(200f, 400f))
        tracker.singleTapUp(2L, secondPress)
        assertEquals(secondPress, tracker.confirm(2L))
    }

    @Test
    fun tapOutsidePageDoesNotReportPress() {
        val tracker = PagePressTracker()
        tracker.begin(1L, "none")
        tracker.singleTapUp(1L, null)
        assertNull(tracker.confirm(1L))
        tracker.begin(2L, "none")
        tracker.singleTapUp(2L, point)
        assertEquals(point, tracker.confirm(2L))
    }

    @Test
    fun edgeTapReportsOnlyWithEdgeTurnsDisabled() {
        val tracker = PagePressTracker()
        tracker.begin(1L, "none")
        tracker.singleTapUp(1L, point, edgeTurn = BookTurnPolicy.Direction.NEXT)
        assertNull(tracker.confirm(1L))
        tracker.begin(2L, "none")
        tracker.singleTapUp(2L, point, edgeTurn = null)
        assertEquals(point, tracker.confirm(2L))
    }
}
