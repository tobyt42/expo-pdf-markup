package dev.terhoeven.expopdfmarkup

internal data class PagePress(val page: Int, val point: AnnotationPoint)

/** Retains the release point until the platform confirms this was a single tap. */
internal class PagePressTracker {
    private var downTime: Long? = null
    private var pendingPress: PagePress? = null

    fun begin(time: Long, annotationMode: String) {
        cancel()
        if (annotationMode == "none") downTime = time
    }

    fun singleTapUp(time: Long, press: PagePress?, edgeTurn: BookTurnPolicy.Direction? = null) {
        if (downTime == time) pendingPress = if (edgeTurn == null) press else null
    }

    fun confirm(time: Long): PagePress? {
        if (downTime != time) return null
        val press = pendingPress
        cancel()
        return press
    }

    fun cancel() {
        downTime = null
        pendingPress = null
    }
}
