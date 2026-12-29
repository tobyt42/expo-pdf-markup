package dev.terhoeven.expopdfmarkup

/** Page placement in the view's unzoomed content, in physical pixels. */
internal data class PagePositionLayout(
    val x: Float,
    val y: Float,
    val pdfHeight: Float,
    val renderScale: Float
) {
    fun contentPoint(point: AnnotationPoint): AnnotationPoint = AnnotationPoint(
        x + point.x * renderScale,
        y + (pdfHeight - point.y) * renderScale
    )

    fun pdfPoint(contentX: Float, contentY: Float): AnnotationPoint = AnnotationPoint(
        (contentX - x) / renderScale,
        pdfHeight - (contentY - y) / renderScale
    )
}

/** PDF coordinates are relative to the visible page, with y increasing upwards. */
internal data class ViewPosition(val page: Int, val point: AnnotationPoint, val zoom: Float) {
    fun toMap(): Map<String, Any> = mapOf(
        "page" to page,
        "point" to mapOf("x" to point.x, "y" to point.y),
        "zoom" to zoom
    )
}

/** Scroll offsets in physical pixels, with zoom relative to the mode's initial fit. */
internal data class ViewportTransform(val panX: Float, val panY: Float, val zoom: Float)

/** The view's positioning calculations, shared by continuous and book mode. */
internal class ViewPositionLayout(
    private val width: Float,
    private val height: Float,
    private val contentWidth: Float,
    private val contentHeight: Float,
    private val pages: List<PagePositionLayout>
) {
    fun showPoint(
        page: Int,
        point: AnnotationPoint,
        topInset: Float,
        current: ViewportTransform
    ): ViewportTransform? {
        val layout = pages.getOrNull(page) ?: return null
        val content = layout.contentPoint(point)
        val x = content.x * current.zoom
        val y = content.y * current.zoom
        val panX = when {
            x < current.panX -> x
            x > current.panX + width -> x - width
            else -> current.panX
        }
        return constrain(ViewportTransform(panX, y - topInset, current.zoom))
    }

    fun getPosition(current: ViewportTransform, bookPage: Int? = null): ViewPosition? {
        val contentX = current.panX / current.zoom
        val contentY = current.panY / current.zoom
        val page = bookPage ?: pages.indexOfLast { it.y <= contentY }.coerceAtLeast(0)
        val layout = pages.getOrNull(page) ?: return null
        return ViewPosition(
            page,
            layout.pdfPoint(contentX, contentY),
            current.zoom
        )
    }

    /** Restore the saved top-left exactly, including margins, subject to the current layout. */
    fun restorePosition(
        position: ViewPosition,
        zoomRange: ClosedFloatingPointRange<Float>
    ): ViewportTransform? {
        val zoom = position.zoom.coerceIn(zoomRange)
        val layout = pages.getOrNull(position.page) ?: return null
        val point = layout.contentPoint(position.point)
        return constrain(ViewportTransform(point.x * zoom, point.y * zoom, zoom))
    }

    private fun constrain(transform: ViewportTransform): ViewportTransform = transform.copy(
        panX = clampPan(transform.panX, contentWidth, transform.zoom, width),
        panY = clampPan(transform.panY, contentHeight, transform.zoom, height)
    )
}

internal fun clampPan(pan: Float, contentSize: Float, zoom: Float, viewportSize: Float): Float =
    pan.coerceIn(0f, maxOf(0f, contentSize * zoom - viewportSize))
