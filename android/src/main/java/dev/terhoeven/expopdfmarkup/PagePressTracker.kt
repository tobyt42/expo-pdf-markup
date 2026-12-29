package dev.terhoeven.expopdfmarkup

internal data class PagePress(val page: Int, val point: AnnotationPoint)

/** Retains the release point until the platform confirms this was a single tap. */
internal class PagePressTracker {
    private var downTime: Long? = null
    private var pendingPress: PagePress? = null

    /** Called from GestureDetector.onDown, after any double-tap cancellation. */
    fun begin(gestureDownTime: Long, annotationMode: String): PagePress? {
        val previous = pendingPress
        cancel()
        if (annotationMode == "none") downTime = gestureDownTime
        return previous
    }

    fun singleTapUp(
        gestureDownTime: Long,
        press: PagePress?,
        edgeTurn: BookTurnPolicy.Direction? = null
    ) {
        if (downTime == gestureDownTime) pendingPress = if (edgeTurn == null) press else null
    }

    fun confirm(gestureDownTime: Long): PagePress? {
        if (downTime != gestureDownTime) return null
        val press = pendingPress
        cancel()
        return press
    }

    fun cancel() {
        downTime = null
        pendingPress = null
    }
}
