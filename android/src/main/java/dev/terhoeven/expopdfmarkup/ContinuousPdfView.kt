package dev.terhoeven.expopdfmarkup

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrixColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.view.GestureDetector
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import android.view.ViewConfiguration
import android.view.animation.DecelerateInterpolator
import android.widget.OverScroller
import androidx.core.view.ViewCompat
import java.util.UUID

/**
 * Draws the PDF and handles touches in both display modes:
 * - continuous: every page stacked in one vertical scroll (the default).
 * - book ([isBookMode]): one page at a time, fitted to the view, turned
 *   sideways. All pages share one content slot; only [BookPager.currentPage]
 *   (plus its neighbour while sliding) is drawn. Swipe-or-pan and edge-tap
 *   decisions come from [BookTurnPolicy]; every turn goes through [turnPage].
 */
class ContinuousPdfView(context: Context) : View(context) {
    data class ScrollState(val panX: Float, val panY: Float, val scale: Float, val page: Int)

    var pendingScrollRestore: ScrollState? = null

    fun captureScrollState(): ScrollState? {
        if (pageBitmaps.isEmpty()) return null
        return ScrollState(panX, panY, currentScale, currentPage)
    }

    /** Book mode lays pages out one at a time. Set before [loadPages]. */
    var isBookMode = false

    var edgeTapsTurnPages = true

    /** The page in view: the one shown in book mode, the one at mid-height in continuous. */
    val currentPage: Int get() = getVisiblePage()

    private val bookPager = BookPager { notifyPageChange() }
    private val density = resources.displayMetrics.density

    /** Screen-space horizontal offset of the shown page while dragging or sliding. */
    private var slideOffset = 0f

    /** The page drawn beside the shown page while dragging or sliding, or -1. */
    private var slideNeighbour = -1
    private var slideAnimator: ValueAnimator? = null

    /** Exact-position animations use the same rendered pages and pan/zoom as gestures. */
    private var positionAnimator: ValueAnimator? = null
    private var positionSlideTarget: ViewportTransform? = null
    private var bookSwipeAction = BookTurnPolicy.SwipeAction.PAN
    private var bookSwipeDownX = 0f
    private var isBookSwiping = false
    private var bookSwipeVelocityX = 0f

    private val pageBitmaps = mutableListOf<Bitmap>()
    private val pageXOffsets = mutableListOf<Float>()
    private val pageYOffsets = mutableListOf<Float>()
    private val pageWidths = mutableListOf<Int>()
    private val pageHeights = mutableListOf<Int>()
    private val renderScales = mutableListOf<Float>()
    private var totalHeight = 0f
    private var contentWidth = 0f
    private val pageGap = (8 * resources.displayMetrics.density).toInt()
    var pageBackgroundColor = Color.rgb(235, 235, 235)

    /** The filter is applied only when drawing the bitmap; changing it never re-lays out pages. */
    var darkPages = false
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    private val darkPagePaint = Paint().apply {
        colorFilter = ColorMatrixColorFilter(
            floatArrayOf(
                -0.81f, 0f, 0f, 0f, 230.775f,
                0f, -0.81f, 0f, 0f, 230.775f,
                0f, 0f, -0.81f, 0f, 230.775f,
                0f, 0f, 0f, 1f, 0f
            )
        )
    }

    private var currentScale = 1f
    private var minScale = 1f
    private var maxScale = 5f
    private var panX = 0f
    private var panY = 0f

    private var lastNotifiedPage = -1

    private val scroller = OverScroller(context)
    private val scaleDetector = ScaleGestureDetector(context, ScaleListener())
    private val gestureDetector = GestureDetector(context, GestureListener())
    private val pagePressTracker = PagePressTracker()
    var onPagePressListener: ((page: Int, point: AnnotationPoint) -> Unit)? = null

    var onPageChangeListener: (
        (page: Int, pageCount: Int, pageWidth: Int, pageHeight: Int) -> Unit
    )? = null

    private val markerLayer = MarkerLayer()
    private val markerRenderer = MarkerRenderer()
    private var markerDown: MotionEvent? = null
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
    private val markerPulses = mutableMapOf<String, Long>()
    private var markerAccessibility: MarkerAccessibility? = null
    private val markerAccessibilityBaseImportance = importantForAccessibility
    private val markerAccessibilityBaseFocusable = isFocusable
    var onMarkerPressListener: ((String) -> Unit)? = null
    var onMarkerMovedListener: ((String, Int, AnnotationPoint) -> Unit)? = null

    fun loadMarkers(json: String?) {
        markerLayer.load(json)
        markersChanged()
    }

    fun resetMarkersForSource() {
        cancelMarkerGesture()
        markerLayer.reset()
        markerPulses.clear()
        markersChanged()
    }

    fun pulseMarker(id: String) {
        if (markerLayer.markers(pageBitmaps.size).none { it.id == id }) return
        markerPulses[id] = SystemClock.uptimeMillis()
        invalidate()
    }

    private fun markersChanged() {
        val accessible = markerLayer.markers(pageBitmaps.size).any {
            it.pressable ||
                it.accessibilityLabel != null
        }
        if (accessible && markerAccessibility == null) {
            markerAccessibility = MarkerAccessibility(this, density, ::markerPlacements) {
                onMarkerPressListener?.invoke(it)
            }
        }
        markerAccessibility?.invalidateRoot()
        if (!accessible && markerAccessibility != null) {
            markerAccessibility = null
            ViewCompat.setAccessibilityDelegate(this, null)
            importantForAccessibility = markerAccessibilityBaseImportance
            isFocusable = markerAccessibilityBaseFocusable
        }
        invalidate()
    }

    override fun dispatchHoverEvent(event: MotionEvent): Boolean =
        markerAccessibility?.dispatchHoverEvent(event) == true || super.dispatchHoverEvent(event)

    override fun dispatchKeyEvent(event: KeyEvent): Boolean =
        markerAccessibility?.dispatchKeyEvent(event) == true || super.dispatchKeyEvent(event)

    override fun onFocusChanged(
        gainFocus: Boolean,
        direction: Int,
        previouslyFocusedRect: android.graphics.Rect?
    ) {
        super.onFocusChanged(gainFocus, direction, previouslyFocusedRect)
        markerAccessibility?.onFocusChanged(gainFocus, direction, previouslyFocusedRect)
    }

    // Annotation state
    private val layers =
        AnnotationLayers({ onAnnotationsChangedListener?.invoke(it) }, { invalidate() })
    var inkPointFormat: InkPointFormat by layers::inkPointFormat

    fun loadAnnotations(json: String?) = layers.loadEditable(json)

    fun loadReadOnlyAnnotations(json: String?) = layers.loadReadOnly(json)

    fun setReadOnlyAnnotationsOpacity(value: Double?) = layers.setReadOnlyOpacity(value)
    var annotationMode: String = "none"
        set(value) {
            if (field == value) return
            field = value
            pagePressTracker.cancel()
            if (value != "ink") {
                isDrawingInk = false
                currentInkPoints.clear()
                inkScreenPath.reset()
            }
            if (value != "highlight" && value != "underline") {
                isDragging = false
                dragStartPoint = null
                dragCurrentPoint = null
            }
            if (value != "move") {
                layers.cancelMove()
            }
            invalidate()
        }
    var annotationColor: String = "#000000"
    var annotationLineWidth: Float = 2f
    var annotationFontFamily: String? = null
    var stampText: String? = null
    var stampSize: Float = 48f
    var onAnnotationsChangedListener: ((String) -> Unit)? = null

    // Ink drawing state
    private var currentInkPoints = mutableListOf<AnnotationPoint>()
    private var isDrawingInk = false
    private var inkScreenPath = Path()

    // Highlight/underline drag state
    private var dragStartPoint: AnnotationPoint? = null
    private var dragCurrentPoint: AnnotationPoint? = null
    private var isDragging = false

    // Text mode callback
    var onTextInputRequested: (
        (page: Int, point: AnnotationPoint, annotation: AnnotationModel?) -> Unit
    )? = null

    /**
     * Renders every page for the current display mode. With [startPage] (a
     * mode switch, rotation or resize) the view stays on that page and does
     * not report it again; without it the view starts at the top.
     */
    fun loadPages(renderer: PdfRenderer, viewWidth: Int, viewHeight: Int, startPage: Int? = null) {
        val keptNotifiedPage = lastNotifiedPage
        recycle()
        if (viewWidth <= 0 || (isBookMode && viewHeight <= 0)) return
        setBackgroundColor(pageBackgroundColor)

        var yOffset = 0f
        for (i in 0 until renderer.pageCount) {
            if (!isBookMode && i > 0) yOffset += pageGap

            val page = renderer.openPage(i)
            val pdfW = page.width
            val pdfH = page.height
            val scale = if (isBookMode) {
                minOf(viewWidth.toFloat() / pdfW, viewHeight.toFloat() / pdfH)
            } else {
                viewWidth.toFloat() / pdfW.toFloat()
            }
            val bmpW = if (isBookMode) maxOf(1, (pdfW * scale).toInt()) else viewWidth
            val bmpH = if (isBookMode) maxOf(1, (pdfH * scale).toInt()) else (pdfH * scale).toInt()

            val bmp = Bitmap.createBitmap(bmpW, bmpH, Bitmap.Config.ARGB_8888)
            Canvas(bmp).drawColor(Color.WHITE)

            val m = Matrix()
            m.setScale(scale, scale)
            page.render(bmp, null, m, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            page.close()

            if (isBookMode) {
                // Every page sits centred in the same view-sized slot.
                pageXOffsets.add((viewWidth - bmpW) / 2f)
                pageYOffsets.add((viewHeight - bmpH) / 2f)
            } else {
                pageXOffsets.add(0f)
                pageYOffsets.add(yOffset)
                yOffset += bmpH
            }
            pageBitmaps.add(bmp)
            pageWidths.add(pdfW)
            pageHeights.add(pdfH)
            renderScales.add(scale)
        }

        totalHeight = if (isBookMode) viewHeight.toFloat() else yOffset
        contentWidth = viewWidth.toFloat()
        currentScale = 1f
        minScale = 1f
        maxScale = 5f
        panX = 0f
        panY = 0f
        lastNotifiedPage = if (startPage != null) keptNotifiedPage else -1
        bookPager.reset(renderer.pageCount, startPage ?: 0)

        if (startPage != null && !isBookMode && startPage in pageYOffsets.indices) {
            panY = pageYOffsets[startPage]
            constrainPan()
        }

        pendingScrollRestore?.let { state ->
            if (isBookMode) {
                bookPager.reset(renderer.pageCount, state.page)
            } else {
                currentScale = state.scale.coerceIn(minScale, maxScale)
                panX = state.panX
                panY = state.panY
                constrainPan()
            }
            pendingScrollRestore = null
        }

        markersChanged()
        notifyPageChange()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (pageBitmaps.isEmpty()) return

        val renderedAnnotations = layers.renderedEditable

        if (isBookMode) {
            drawBookPages(canvas, renderedAnnotations)
        } else {
            canvas.save()
            canvas.translate(-panX, -panY)
            canvas.scale(currentScale, currentScale)

            for (i in pageBitmaps.indices) {
                val pageTop = pageYOffsets[i] * currentScale
                val pageBottom = pageTop + pageBitmaps[i].height * currentScale
                val visibleTop = panY
                val visibleBottom = panY + height

                // Only draw pages that are visible
                if (pageBottom >= visibleTop && pageTop <= visibleBottom) {
                    drawPage(canvas, i, renderedAnnotations)
                }
            }

            canvas.restore()
        }

        // Draw live ink preview (in screen coordinates)
        if (isDrawingInk && currentInkPoints.size > 1) {
            val paint = Paint().apply {
                color = DarkPageColors.annotationPaint(annotationColor, darkPages)
                strokeWidth = annotationLineWidth * currentScale
                style = Paint.Style.STROKE
                isAntiAlias = true
                strokeCap = Paint.Cap.ROUND
                strokeJoin = Paint.Join.ROUND
            }
            canvas.drawPath(inkScreenPath, paint)
        }

        // Draw drag preview for highlight/underline
        if (isDragging && dragStartPoint != null && dragCurrentPoint != null) {
            val startSP = dragStartPoint!!
            val curSP = dragCurrentPoint!!
            val previewAlpha = if (annotationMode == "highlight") 80 else 255
            val paint = Paint().apply {
                color = DarkPageColors.annotationPaint(annotationColor, darkPages)
                alpha = DarkPageColors.markupAlpha(color, previewAlpha, darkPages)
                style = if (annotationMode == "highlight") Paint.Style.FILL else Paint.Style.STROKE
                strokeWidth = if (annotationMode == "underline") 1f * currentScale else 0f
                isAntiAlias = true
            }
            val left = minOf(startSP.x, curSP.x)
            val top = minOf(startSP.y, curSP.y)
            val right = maxOf(startSP.x, curSP.x)
            val bottom = maxOf(startSP.y, curSP.y)
            if (annotationMode == "underline") {
                canvas.drawLine(left, bottom, right, bottom, paint)
            } else {
                canvas.drawRect(left, top, right, bottom, paint)
            }
        }
        drawMarkers(canvas)
    }

    /** All marker overlays are drawn after both annotation layers and the live tool previews. */
    private fun drawMarkers(canvas: Canvas) {
        val now = SystemClock.uptimeMillis()
        markerPulses.entries.removeAll { now - it.value >= 1000L }
        val animate = markerPulses.isNotEmpty() && animationsEnabled()
        val placements = markerPlacements()
        markerAccessibility?.viewportChanged(placements)
        for (placement in placements) {
            val pulse = markerPulses[placement.marker.id]?.let { start ->
                if (animate) {
                    kotlin.math.sin(
                        (now - start) / 1000f * Math.PI.toFloat()
                    ).coerceAtLeast(0f)
                } else {
                    0f
                }
            }
            val page = markerPageBounds(placement.marker.page) ?: continue
            canvas.save()
            canvas.clipRect(page.x, page.y, page.x + page.width, page.y + page.height)
            markerRenderer.draw(canvas, placement, pulse, darkPages)
            canvas.restore()
        }
        if (animate) {
            postInvalidateOnAnimation()
        } else if (markerPulses.isNotEmpty()) {
            postInvalidateDelayed(1000L)
        }
    }

    private fun markerPageTransform(page: Int): ViewportTransform? {
        if (page !in pageBitmaps.indices) return null
        if (!isBookMode) return currentTransform()
        if (page == bookPager.currentPage) return currentTransform().copy(panX = panX - slideOffset)
        if (page != slideNeighbour) return null
        val side = if (page > bookPager.currentPage) 1f else -1f
        val target = positionSlideTarget ?: ViewportTransform(0f, 0f, 1f)
        return target.copy(panX = target.panX - slideOffset - side * width)
    }

    private fun markerPageBounds(page: Int): AnnotationBounds? {
        val transform = markerPageTransform(page) ?: return null
        return AnnotationBounds(
            pageXOffsets[page] * transform.zoom - transform.panX,
            pageYOffsets[page] * transform.zoom - transform.panY,
            pageWidths[page] * renderScales[page] * transform.zoom,
            pageHeights[page] * renderScales[page] * transform.zoom
        )
    }

    private fun markerPlacements(): List<MarkerPlacement> =
        markerLayer.markers(pageBitmaps.size).mapNotNull { marker ->
            val page = markerPageBounds(marker.page) ?: return@mapNotNull null
            if (page.x + page.width < 0f || page.x > width || page.y + page.height < 0f ||
                page.y > height
            ) {
                return@mapNotNull null
            }
            val transform = markerPageTransform(marker.page) ?: return@mapNotNull null
            val layout = pagePositionLayout(marker.page)
            val scale = layout.renderScale * transform.zoom
            val content = layout.contentPoint(marker.point)
            val center = AnnotationPoint(
                content.x * transform.zoom - transform.panX,
                content.y * transform.zoom - transform.panY
            )
            if (!center.x.isFinite() || !center.y.isFinite() || !(marker.size * scale).isFinite()) {
                return@mapNotNull null
            }
            markerRenderer.place(marker, center, scale, page)
        }

    /** Draws page [i] and its markup in content space, at its layout offset. */
    private fun drawPage(canvas: Canvas, i: Int, renderedAnnotations: List<AnnotationModel>) {
        canvas.save()
        canvas.translate(pageXOffsets[i], 0f)
        canvas.drawBitmap(
            pageBitmaps[i],
            0f,
            pageYOffsets[i],
            if (darkPages) darkPagePaint else null
        )
        AnnotationRenderer.drawAnnotations(
            canvas,
            layers.readOnly,
            i,
            pageYOffsets[i],
            renderScales[i],
            pageHeights[i],
            context,
            opacity = layers.readOnlyOpacity,
            darkPages = darkPages
        )
        AnnotationRenderer.drawAnnotations(
            canvas,
            renderedAnnotations,
            i,
            pageYOffsets[i],
            renderScales[i],
            pageHeights[i],
            context,
            darkPages = darkPages
        )
        if (annotationMode == "move" || annotationMode == "eraser") {
            AnnotationRenderer.drawEditingAffordances(
                canvas,
                renderedAnnotations,
                i,
                pageYOffsets[i],
                renderScales[i],
                pageHeights[i],
                currentScale
            )
        }
        canvas.restore()
    }

    /** Book mode: the shown page, plus its neighbour beside it while sliding. */
    private fun drawBookPages(canvas: Canvas, renderedAnnotations: List<AnnotationModel>) {
        val shown = bookPager.currentPage
        if (shown !in pageBitmaps.indices) return

        canvas.save()
        canvas.translate(slideOffset - panX, -panY)
        canvas.scale(currentScale, currentScale)
        drawPage(canvas, shown, renderedAnnotations)
        canvas.restore()

        if (slideNeighbour in pageBitmaps.indices && slideNeighbour != shown) {
            // The next page waits off the right edge, the previous off the left.
            val side = if (slideNeighbour > shown) 1f else -1f
            canvas.save()
            canvas.translate(slideOffset + side * width, 0f)
            positionSlideTarget?.let { target ->
                canvas.translate(-target.panX, -target.panY)
                canvas.scale(target.zoom, target.zoom)
            }
            drawPage(canvas, slideNeighbour, renderedAnnotations)
            canvas.restore()
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        // Hold off parent interception (e.g. gesture-handler root, scroll
        // containers) for the duration of each gesture only; leaving it set
        // permanently can strand ancestors shared with sibling screens.
        TouchInterceptPolicy.disallowInterceptFor(event.actionMasked)?.let {
            parent?.requestDisallowInterceptTouchEvent(it)
        }

        if (event.actionMasked == MotionEvent.ACTION_DOWN) cancelPositionMove()

        // A new touch in book mode lands any slide still running, so markup
        // and taps always act on the page that is fully in view.
        if (isBookMode && event.actionMasked == MotionEvent.ACTION_DOWN) {
            slideAnimator?.end()
        }

        if (handleMarkerTouch(event)) return true
        return handleDocumentTouch(event)
    }

    /** Delay only a touch that starts on an interactive marker. A nonmovable marker drag
     * replays its original down into the normal document/tool path. */
    private fun handleMarkerTouch(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            cancelMarkerGesture()
            val placement =
                hitMarker(markerPlacements(), AnnotationPoint(event.x, event.y), density)
                    ?: return false
            val touch = screenToPdfPoint(event.x, event.y, placement.marker.page) ?: return false
            scroller.forceFinished(true)
            if (placement.marker.pressable) cancelDocumentTapForMarker(event)
            markerLayer.begin(placement.marker, touch.point)
            markerDown = MotionEvent.obtain(event)
            return true
        }
        val down = markerDown ?: return false
        val page = markerLayer.activePage
        if (page == null) {
            // Marker props changed mid-gesture. Wait for the next new touch before tools resume.
            if (event.actionMasked == MotionEvent.ACTION_UP ||
                event.actionMasked == MotionEvent.ACTION_CANCEL
            ) {
                cancelMarkerGesture()
            }
            return true
        }
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE, MotionEvent.ACTION_UP -> {
                val dx = event.x - down.x
                val dy = event.y - down.y
                val passedSlop = dx * dx + dy * dy > touchSlop * touchSlop
                val touch = screenToPdfPoint(event.x, event.y, page) ?: return true
                val wasMoving = markerLayer.isMoving
                val action = markerLayer.drag(
                    touch.point,
                    passedSlop,
                    pageWidths[page].toFloat(),
                    pageHeights[page].toFloat()
                )
                if (action == MarkerDragAction.MOVING &&
                    !wasMoving
                ) {
                    cancelDocumentTapForMarker(down)
                }
                if (action == MarkerDragAction.PASS_THROUGH) {
                    markerDown = null
                    handleDocumentTouch(down)
                    down.recycle()
                    return false
                }
                if (event.actionMasked == MotionEvent.ACTION_UP) {
                    val result = markerLayer.finish(
                        event.eventTime - down.eventTime < ViewConfiguration.getLongPressTimeout()
                    )
                    if (result == MarkerGestureResult.PassThrough) {
                        markerDown = null
                        handleDocumentTouch(down)
                        down.recycle()
                        return false
                    }
                    cancelMarkerGesture()
                    when (result) {
                        is MarkerGestureResult.Pressed -> onMarkerPressListener?.invoke(result.id)

                        is MarkerGestureResult.Moved -> onMarkerMovedListener?.invoke(
                            result.id,
                            result.page,
                            result.point
                        )

                        MarkerGestureResult.PassThrough, null -> Unit
                    }
                    markersChanged()
                } else if (action == MarkerDragAction.MOVING) {
                    invalidate()
                }
            }

            MotionEvent.ACTION_POINTER_DOWN -> {
                markerLayer.cancel()
                markerDown = null
                handleDocumentTouch(down)
                down.recycle()
                invalidate()
                return false
            }

            MotionEvent.ACTION_CANCEL -> cancelMarkerGesture()
        }
        return true
    }

    private fun cancelDocumentTapForMarker(event: MotionEvent) {
        // This down belongs to a distinct marker gesture, so confirm an earlier page tap
        // and prevent a future ordinary tap from double-tapping across the marker press.
        pagePressTracker.begin(event.downTime, annotationMode)?.let {
            onPagePressListener?.invoke(it.page, it.point)
        }
        pagePressTracker.cancel()
        val cancel = MotionEvent.obtain(event).apply { action = MotionEvent.ACTION_CANCEL }
        gestureDetector.onTouchEvent(cancel)
        cancel.recycle()
    }

    private fun cancelMarkerGesture() {
        if (markerDown == null) return
        markerLayer.cancel()
        markerDown?.recycle()
        markerDown = null
        invalidate()
    }

    private fun handleDocumentTouch(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_CANCEL -> pagePressTracker.cancel()
        }

        // Always let scale detector handle pinch zoom
        scaleDetector.onTouchEvent(event)

        // If scaling with two fingers, don't process as annotation gesture
        if (scaleDetector.isInProgress) {
            pagePressTracker.cancel()
            if (isBookSwiping) settleBookSwipe()
            return true
        }

        when (annotationMode) {
            "ink" -> {
                if (event.pointerCount == 1) {
                    handleInkTouch(event)
                    return true
                }
            }

            "highlight", "underline" -> {
                if (event.pointerCount == 1) {
                    handleDragTouch(event)
                    return true
                }
            }

            "eraser" -> {
                if (event.action == MotionEvent.ACTION_UP && event.pointerCount == 1) {
                    handleEraserTap(event)
                }
                gestureDetector.onTouchEvent(event)
                return true
            }

            "move" -> {
                if (event.pointerCount == 1) {
                    handleMoveTouch(event)
                    return true
                }
            }

            "text" -> {
                if (event.action == MotionEvent.ACTION_UP && event.pointerCount == 1) {
                    handleTextTap(event)
                }
                gestureDetector.onTouchEvent(event)
                return true
            }

            "stamp" -> {
                if (event.action == MotionEvent.ACTION_UP && event.pointerCount == 1) {
                    handleStampTap(event)
                }
                gestureDetector.onTouchEvent(event)
                return true
            }

            else -> {
                // "none" mode — normal scroll/zoom (book mode: swipe turns at fit)
                gestureDetector.onTouchEvent(event)
                if (isBookMode) {
                    val action = event.actionMasked
                    if (action == MotionEvent.ACTION_UP) releaseBookSwipe()
                    if (action == MotionEvent.ACTION_CANCEL) settleBookSwipe()
                }
            }
        }

        return true
    }

    /**
     * Cancels any in-progress gesture (ink stroke, drag, move, fling) and
     * releases the parent touch-intercept hold. Needed when the gesture is
     * interrupted without a final ACTION_UP/ACTION_CANCEL — device lock
     * (window focus loss) or view teardown — so that no stale touch state
     * survives on this view or its ancestors. An interrupted ink stroke is
     * discarded rather than committed.
     */
    fun cancelActiveGestures() {
        cancelMarkerGesture()
        pagePressTracker.cancel()
        cancelPositionMove()
        isDrawingInk = false
        currentInkPoints.clear()
        inkScreenPath.reset()
        isDragging = false
        dragStartPoint = null
        dragCurrentPoint = null
        layers.cancelMove()
        scroller.forceFinished(true)
        slideAnimator?.end()
        isBookSwiping = false
        slideOffset = 0f
        slideNeighbour = -1
        parent?.requestDisallowInterceptTouchEvent(false)
        invalidate()
    }

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        if (!hasWindowFocus) cancelActiveGestures()
    }

    override fun onDetachedFromWindow() {
        cancelActiveGestures()
        super.onDetachedFromWindow()
    }

    // --- Book mode turning ---

    /**
     * Turns one page in book mode: slides to the neighbouring page, or
     * bounces at either end. The new page starts at fit, and onPageChanged
     * fires once when the slide lands. Swipes and edge taps call this after
     * [BookTurnPolicy] allows them; hardware keys can call it directly.
     * Returns false when nothing could turn (not book mode, nothing loaded).
     */
    fun turnPage(direction: BookTurnPolicy.Direction): Boolean {
        cancelPositionMove()
        if (!isBookMode || pageBitmaps.isEmpty()) return false
        // Land a slide still running first, so rapid turns each count.
        val wasSliding = slideAnimator != null
        slideAnimator?.end()
        if (wasSliding) slideOffset = 0f
        isBookSwiping = false
        resetToFit()

        when (val turn = bookPager.turn(direction)) {
            is BookPager.Turn.Slide -> {
                slideNeighbour = turn.to
                // Next slides the page off to the left, previous to the right.
                animateSlideOffset(slideOffset, -direction.delta * width.toFloat()) {
                    slideOffset = 0f
                    slideNeighbour = -1
                    bookPager.finishSlide()
                }
            }

            is BookPager.Turn.Bounce -> {
                slideNeighbour = -1
                if (slideOffset != 0f) {
                    // Released a rubber-banded drag at an end: spring back.
                    animateSlideOffset(slideOffset, 0f) {}
                } else {
                    val nudge = -direction.delta * width * BOUNCE_FRACTION
                    animateSlideOffset(0f, nudge, BOUNCE_DURATION_MS) {
                        animateSlideOffset(nudge, 0f, BOUNCE_DURATION_MS) {}
                    }
                }
            }
        }
        return true
    }

    private fun bookEdgeTapTurn(e: MotionEvent): BookTurnPolicy.Direction? =
        BookTurnPolicy.edgeTapTurnFor(
            annotationMode,
            currentScale,
            e.x,
            width.toFloat(),
            density,
            edgeTapsTurnPages
        )

    private fun resetToFit() {
        scroller.forceFinished(true)
        currentScale = minScale
        panX = 0f
        panY = 0f
    }

    private fun animateSlideOffset(
        from: Float,
        to: Float,
        durationMs: Long = SLIDE_DURATION_MS,
        onEnd: () -> Unit
    ) {
        slideAnimator?.removeAllListeners()
        slideAnimator?.cancel()
        slideOffset = from
        val animator = ValueAnimator.ofFloat(from, to).apply {
            duration = durationMs
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                slideOffset = it.animatedValue as Float
                invalidate()
            }
        }
        animator.addListener(object : AnimatorListenerAdapter() {
            override fun onAnimationEnd(a: Animator) {
                if (slideAnimator === animator) slideAnimator = null
                slideOffset = to
                onEnd()
                invalidate()
            }
        })
        slideAnimator = animator
        animator.start()
    }

    /** Book mode swipe that is following the finger, at fit. */
    private fun dragBookSwipe(totalDx: Float) {
        isBookSwiping = true
        val neighbour = bookPager.currentPage + if (totalDx < 0f) 1 else -1
        if (neighbour in pageBitmaps.indices) {
            slideNeighbour = neighbour
            slideOffset = totalDx
        } else {
            // Nothing that way: rubber-band so the bounce is felt.
            slideNeighbour = -1
            slideOffset = totalDx * RUBBER_BAND
        }
        invalidate()
    }

    private fun releaseBookSwipe() {
        if (!isBookSwiping) return
        isBookSwiping = false
        val totalDx = if (slideNeighbour >= 0) slideOffset else slideOffset / RUBBER_BAND
        val direction = BookTurnPolicy.swipeReleaseTurnFor(
            dragX = totalDx,
            velocityX = bookSwipeVelocityX,
            viewWidth = width.toFloat(),
            flingVelocity = FLING_VELOCITY_DP * density
        )
        if (direction != null) turnPage(direction) else settleBookSwipe()
    }

    private fun settleBookSwipe() {
        isBookSwiping = false
        animateSlideOffset(slideOffset, 0f) { slideNeighbour = -1 }
    }

    // --- Ink mode ---

    private fun handleInkTouch(event: MotionEvent) {
        when (event.action) {
            MotionEvent.ACTION_DOWN -> {
                isDrawingInk = true
                currentInkPoints.clear()
                inkScreenPath.reset()
                val pt = AnnotationPoint(event.x, event.y)
                currentInkPoints.add(pt)
                inkScreenPath.moveTo(event.x, event.y)
            }

            MotionEvent.ACTION_MOVE -> {
                if (isDrawingInk) {
                    val pt = AnnotationPoint(event.x, event.y)
                    currentInkPoints.add(pt)
                    inkScreenPath.lineTo(event.x, event.y)
                    invalidate()
                }
            }

            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (isDrawingInk && currentInkPoints.size >= 1) {
                    finishInkStroke()
                }
                isDrawingInk = false
                inkScreenPath.reset()
                invalidate()
            }
        }
    }

    private fun finishInkStroke() {
        // Convert screen points to PDF page coordinates
        val pdfPoints = mutableListOf<AnnotationPoint>()
        var pageIndex = -1

        for (screenPt in currentInkPoints) {
            val contentX = (screenPt.x + panX) / currentScale
            val contentY = (screenPt.y + panY) / currentScale
            val pi = pageIndexAtContentY(contentY)
            if (pageIndex == -1) pageIndex = pi
            if (pi != pageIndex || pi < 0) continue

            pdfPoints.add(pagePositionLayout(pi).pdfPoint(contentX, contentY))
        }

        if (pdfPoints.isEmpty() || pageIndex < 0) return

        val annotation = AnnotationModel(
            id = UUID.randomUUID().toString(),
            type = "ink",
            page = pageIndex,
            color = annotationColor,
            lineWidth = annotationLineWidth,
            paths = listOf(pdfPoints),
            createdAt = System.currentTimeMillis() / 1000.0
        )
        layers.add(annotation)
    }

    // --- Highlight/Underline drag mode ---

    private fun handleDragTouch(event: MotionEvent) {
        when (event.action) {
            MotionEvent.ACTION_DOWN -> {
                isDragging = true
                dragStartPoint = AnnotationPoint(event.x, event.y)
                dragCurrentPoint = dragStartPoint
            }

            MotionEvent.ACTION_MOVE -> {
                if (isDragging) {
                    dragCurrentPoint = AnnotationPoint(event.x, event.y)
                    invalidate()
                }
            }

            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (isDragging && dragStartPoint != null && dragCurrentPoint != null) {
                    finishDragAnnotation()
                }
                isDragging = false
                dragStartPoint = null
                dragCurrentPoint = null
                invalidate()
            }
        }
    }

    private fun finishDragAnnotation() {
        val start = dragStartPoint ?: return
        val end = dragCurrentPoint ?: return

        // Convert screen points to content space
        val startCX = (start.x + panX) / currentScale
        val startCY = (start.y + panY) / currentScale
        val endCX = (end.x + panX) / currentScale
        val endCY = (end.y + panY) / currentScale

        val pageIndex = pageIndexAtContentY(startCY)
        if (pageIndex < 0) return

        val layout = pagePositionLayout(pageIndex)
        val pdfStart = layout.pdfPoint(startCX, startCY)
        val pdfEnd = layout.pdfPoint(endCX, endCY)

        val left = minOf(pdfStart.x, pdfEnd.x)
        val right = maxOf(pdfStart.x, pdfEnd.x)
        val bottom = minOf(pdfStart.y, pdfEnd.y)
        val top = maxOf(pdfStart.y, pdfEnd.y)
        val w = right - left
        val h = top - bottom

        if (w < 2f && h < 2f) return // too small

        val annotation = AnnotationModel(
            id = UUID.randomUUID().toString(),
            type = annotationMode,
            page = pageIndex,
            color = annotationColor,
            alpha = if (annotationMode == "highlight") 0.5f else null,
            bounds = AnnotationBounds(left, bottom, w, h),
            createdAt = System.currentTimeMillis() / 1000.0
        )
        layers.add(annotation)
    }

    // --- Eraser mode ---

    private fun handleEraserTap(event: MotionEvent) {
        val pdfTouch = screenToPdfPoint(event.x, event.y) ?: return
        layers.eraseAt(pdfTouch.point, pdfTouch.pageIndex)
    }

    private fun handleMoveTouch(event: MotionEvent) {
        when (event.action) {
            MotionEvent.ACTION_DOWN -> {
                val pdfTouch = screenToPdfPoint(event.x, event.y) ?: return
                layers.beginMove(pdfTouch.point, pdfTouch.pageIndex)
            }

            MotionEvent.ACTION_MOVE -> {
                val page = layers.movingPage ?: return
                val pdfTouch = screenToPdfPoint(event.x, event.y, page) ?: return
                layers.previewMove(
                    pdfTouch.point,
                    pageWidths[page].toFloat(),
                    pageHeights[page].toFloat()
                )
            }

            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> layers.finishMove()
        }
    }

    // --- Text mode ---

    private fun handleTextTap(event: MotionEvent) {
        val pdfTouch = screenToPdfPoint(event.x, event.y) ?: return
        val point = pdfTouch.point
        val annotation = layers.textTarget(point, pdfTouch.pageIndex)
        onTextInputRequested?.invoke(pdfTouch.pageIndex, point, annotation)
    }

    fun addTextAnnotation(page: Int, point: AnnotationPoint, text: String) {
        val annotation = buildTextAnnotation(text = text, page = page, point = point)
        layers.add(annotation)
    }

    fun updateTextAnnotation(annotationId: String, text: String) {
        layers.updateText(annotationId) { existing ->
            buildTextAnnotation(text = text, page = existing.page, existing = existing)
        }
    }

    private fun buildTextAnnotation(
        text: String,
        page: Int,
        point: AnnotationPoint? = null,
        existing: AnnotationModel? = null
    ): AnnotationModel {
        val fontSize = existing?.fontSize ?: 16f
        val padding = 4f
        val paint = Paint().apply {
            textSize = fontSize
            typeface = AnnotationRenderer.resolveTypeface(
                context,
                existing?.fontFamily ?: annotationFontFamily
            )
        }
        val textWidth = paint.measureText(text)
        val height = fontSize * 1.2f + padding * 2
        val bounds = if (existing != null && existing.bounds != null) {
            AnnotationBounds(
                existing.bounds.x,
                existing.bounds.y + existing.bounds.height - height,
                textWidth + padding * 2,
                height
            )
        } else {
            val anchorPoint = requireNotNull(point)
            AnnotationBounds(
                anchorPoint.x,
                anchorPoint.y - fontSize - padding,
                textWidth + padding * 2,
                height
            )
        }

        return AnnotationModel(
            id = existing?.id ?: UUID.randomUUID().toString(),
            type = existing?.type ?: "freeText",
            page = existing?.page ?: page,
            color = existing?.color ?: annotationColor,
            bounds = bounds,
            contents = text,
            fontSize = fontSize,
            fontFamily = existing?.fontFamily ?: annotationFontFamily,
            createdAt = existing?.createdAt ?: System.currentTimeMillis() / 1000.0
        )
    }

    // --- Stamp mode ---

    private fun handleStampTap(event: MotionEvent) {
        val text = stampText ?: return
        val pdfTouch = screenToPdfPoint(event.x, event.y) ?: return
        val half = stampSize / 2f
        val annotation = AnnotationModel(
            id = UUID.randomUUID().toString(),
            type = "stamp",
            page = pdfTouch.pageIndex,
            color = annotationColor,
            bounds = AnnotationBounds(
                pdfTouch.point.x - half,
                pdfTouch.point.y - half,
                stampSize,
                stampSize
            ),
            text = text,
            createdAt = System.currentTimeMillis() / 1000.0
        )
        layers.add(annotation)
    }

    // --- Helpers ---

    private fun pageIndexAtContentY(contentY: Float): Int {
        // Book mode: every page shares one slot, so a touch is on the page shown.
        if (isBookMode) return bookPager.currentPage
        for (i in pageYOffsets.indices.reversed()) {
            if (pageYOffsets[i] <= contentY) return i
        }
        return 0
    }

    private data class PdfTouchPoint(val pageIndex: Int, val point: AnnotationPoint)

    private fun screenToPdfPoint(
        screenX: Float,
        screenY: Float,
        forcedPageIndex: Int? = null,
        requireWithinPage: Boolean = false
    ): PdfTouchPoint? {
        val contentX = (screenX + panX) / currentScale
        val contentY = (screenY + panY) / currentScale
        val pageIndex = forcedPageIndex ?: pageIndexAtContentY(contentY)
        if (pageIndex < 0 || pageIndex >= pageYOffsets.size) return null

        val localX = contentX - pageXOffsets[pageIndex]
        val localY = contentY - pageYOffsets[pageIndex]
        if (requireWithinPage) {
            val bitmap = pageBitmaps[pageIndex]
            if (localX < 0f || localX > bitmap.width || localY < 0f || localY > bitmap.height) {
                return null
            }
        }
        return PdfTouchPoint(pageIndex, pagePositionLayout(pageIndex).pdfPoint(contentX, contentY))
    }

    override fun computeScroll() {
        if (scroller.computeScrollOffset()) {
            panX = scroller.currX.toFloat()
            panY = scroller.currY.toFloat()
            constrainPan()
            invalidate()
            notifyPageChange()
        }
    }

    private fun constrainPan() {
        panX = clampPan(panX, contentWidth, currentScale, width.toFloat())
        panY = clampPan(panY, totalHeight, currentScale, height.toFloat())
    }

    private fun pagePositionLayout(page: Int) = PagePositionLayout(
        pageXOffsets[page],
        pageYOffsets[page],
        pageHeights[page].toFloat(),
        renderScales[page]
    )

    private fun positionLayout() = ViewPositionLayout(
        width.toFloat(),
        height.toFloat(),
        contentWidth,
        totalHeight,
        pageYOffsets.indices.map(::pagePositionLayout)
    )

    private fun currentTransform() = ViewportTransform(panX, panY, currentScale)

    private fun applyTransform(transform: ViewportTransform) {
        currentScale = transform.zoom
        panX = transform.panX
        panY = transform.panY
    }

    /** The top-left of the viewport, including the margin or gap if applicable. */
    internal fun getPosition(): ViewPosition? {
        cancelPositionMove()
        if (width <= 0 || height <= 0) return null
        return positionLayout().getPosition(
            currentTransform().copy(panX = panX - slideOffset),
            bookPage = if (isBookMode) bookPager.currentPage else null
        )
    }

    internal fun showPoint(
        page: Int,
        point: AnnotationPoint,
        topInset: Float,
        animated: Boolean,
        onComplete: (Boolean) -> Unit
    ) {
        cancelPositionMove()
        if (width <= 0 || height <= 0 || !point.x.isFinite() || !point.y.isFinite() ||
            !topInset.isFinite()
        ) {
            onComplete(false)
            return
        }
        // View coordinates from JavaScript are density-independent points.
        val target = positionLayout().showPoint(page, point, topInset * density, currentTransform())
        moveToPosition(page, target, animated, onComplete)
    }

    internal fun restorePosition(
        position: ViewPosition,
        animated: Boolean,
        onComplete: (Boolean) -> Unit
    ) {
        cancelPositionMove()
        if (width <= 0 || height <= 0 || !position.zoom.isFinite() || position.zoom <= 0f ||
            !position.point.x.isFinite() || !position.point.y.isFinite()
        ) {
            onComplete(false)
            return
        }
        val target = positionLayout().restorePosition(position, minScale..maxScale)
        moveToPosition(position.page, target, animated, onComplete)
    }

    private fun cancelPositionMove() {
        positionAnimator?.cancel()
    }

    private fun clearBookSlide() {
        slideAnimator?.removeAllListeners()
        slideAnimator?.cancel()
        slideAnimator = null
        isBookSwiping = false
        slideOffset = 0f
        slideNeighbour = -1
    }

    private fun animationsEnabled(): Boolean = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        ValueAnimator.areAnimatorsEnabled()
    } else {
        Settings.Global.getFloat(
            context.contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE,
            1f
        ) !=
            0f
    }

    private fun moveToPosition(
        page: Int,
        target: ViewportTransform?,
        animated: Boolean,
        onComplete: (Boolean) -> Unit
    ) {
        if (target == null || !target.panX.isFinite() || !target.panY.isFinite()) {
            onComplete(false)
            return
        }
        scroller.forceFinished(true)
        if (isBookMode) {
            clearBookSlide()
            bookPager.jumpTo(bookPager.currentPage)
        }

        val start = currentTransform()
        val changingBookPage = isBookMode && page != bookPager.currentPage
        fun land() {
            applyTransform(target)
            constrainPan()
            if (isBookMode) bookPager.jumpTo(page)
            invalidate()
            notifyPageChange()
        }
        if (!animated || !animationsEnabled() || (!changingBookPage && start == target)) {
            land()
            onComplete(true)
            return
        }

        val slideDistance = if (changingBookPage) {
            slideNeighbour = page
            positionSlideTarget = target
            if (page > bookPager.currentPage) -width.toFloat() else width.toFloat()
        } else {
            0f
        }
        val animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = SLIDE_DURATION_MS
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                val fraction = it.animatedValue as Float
                if (changingBookPage) {
                    slideOffset = fraction * slideDistance
                } else {
                    applyTransform(
                        ViewportTransform(
                            start.panX + (target.panX - start.panX) * fraction,
                            start.panY + (target.panY - start.panY) * fraction,
                            start.zoom + (target.zoom - start.zoom) * fraction
                        )
                    )
                    constrainPan()
                    notifyPageChange()
                }
                invalidate()
            }
        }
        animator.addListener(object : AnimatorListenerAdapter() {
            private var cancelled = false

            override fun onAnimationCancel(animation: Animator) {
                cancelled = true
            }

            override fun onAnimationEnd(animation: Animator) {
                positionAnimator = null
                if (changingBookPage) {
                    positionSlideTarget = null
                    slideNeighbour = -1
                    slideOffset = 0f
                }
                if (!cancelled) land() else invalidate()
                onComplete(!cancelled)
            }
        })
        positionAnimator = animator
        animator.start()
    }

    private fun getVisiblePage(): Int {
        if (isBookMode) return bookPager.currentPage
        val centerY = (panY + height / 2f) / currentScale
        for (i in pageYOffsets.indices.reversed()) {
            if (pageYOffsets[i] <= centerY) return i
        }
        return 0
    }

    fun scrollToPage(pageIndex: Int) {
        cancelPositionMove()
        if (pageIndex < 0 || pageIndex >= pageYOffsets.size) return
        if (isBookMode) {
            // The page prop jumps straight there, at fit, with no slide.
            clearBookSlide()
            resetToFit()
            bookPager.jumpTo(pageIndex) // reports through notifyPageChange
            invalidate()
            return
        }
        panY = pageYOffsets[pageIndex] * currentScale
        constrainPan()
        invalidate()
        notifyPageChange()
    }

    private fun notifyPageChange() {
        val page = getVisiblePage()
        if (page != lastNotifiedPage) {
            lastNotifiedPage = page
            val pw = if (page < pageWidths.size) pageWidths[page] else 0
            val ph = if (page < pageHeights.size) pageHeights[page] else 0
            markerAccessibility?.invalidateRoot()
            onPageChangeListener?.invoke(page, pageBitmaps.size, pw, ph)
        }
    }

    fun recycle() {
        cancelMarkerGesture()
        pagePressTracker.cancel()
        cancelPositionMove()
        scroller.forceFinished(true)
        pageBitmaps.forEach { it.recycle() }
        pageBitmaps.clear()
        pageXOffsets.clear()
        pageYOffsets.clear()
        clearBookSlide()
        pageWidths.clear()
        pageHeights.clear()
        renderScales.clear()
        currentInkPoints.clear()
        inkScreenPath.reset()
        dragStartPoint = null
        dragCurrentPoint = null
        isDragging = false
        isDrawingInk = false
        layers.cancelMove()
        totalHeight = 0f
        lastNotifiedPage = -1
    }

    private companion object {
        const val SLIDE_DURATION_MS = 250L
        const val BOUNCE_DURATION_MS = 120L

        /** How far an edge tap or key nudges the page at either end. */
        const val BOUNCE_FRACTION = 0.06f

        /** How much of the finger's travel the page follows at either end. */
        const val RUBBER_BAND = 0.3f

        /** A release faster than this turns the page even after a short drag. */
        const val FLING_VELOCITY_DP = 500f
    }

    private inner class ScaleListener : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        override fun onScale(detector: ScaleGestureDetector): Boolean {
            val oldScale = currentScale
            currentScale = (currentScale * detector.scaleFactor).coerceIn(minScale, maxScale)
            val ratio = currentScale / oldScale
            panX = (panX + detector.focusX) * ratio - detector.focusX
            panY = (panY + detector.focusY) * ratio - detector.focusY
            constrainPan()
            invalidate()
            return true
        }

        override fun onScaleBegin(detector: ScaleGestureDetector): Boolean = true
    }

    private inner class GestureListener : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(e: MotionEvent): Boolean {
            // GestureDetector calls onDoubleTap before onDown for a recognized double-tap.
            // Otherwise a new down removes the previous confirmation message, so deliver any
            // still-pending distinct press here before tracking the new gesture.
            pagePressTracker.begin(e.downTime, annotationMode)?.let { press ->
                onPagePressListener?.invoke(press.page, press.point)
            }
            // Turn or pan is decided once per gesture, at touch down.
            bookSwipeAction = if (isBookMode) {
                BookTurnPolicy.swipeActionFor(annotationMode, currentScale)
            } else {
                BookTurnPolicy.SwipeAction.PAN
            }
            bookSwipeDownX = e.x
            bookSwipeVelocityX = 0f
            return true
        }

        override fun onSingleTapUp(e: MotionEvent): Boolean {
            val direction = if (isBookMode) bookEdgeTapTurn(e) else null
            // Capture the release point before the double-tap timeout; the view may
            // have moved by the time the platform confirms this tap.
            val touch = screenToPdfPoint(e.x, e.y, requireWithinPage = true)
            pagePressTracker.singleTapUp(
                e.downTime,
                touch?.let {
                    PagePress(it.pageIndex, it.point)
                },
                direction
            )
            if (direction != null) {
                turnPage(direction)
                return true
            }
            return false
        }

        override fun onSingleTapConfirmed(e: MotionEvent): Boolean {
            val press = pagePressTracker.confirm(e.downTime) ?: return false
            onPagePressListener?.invoke(press.page, press.point)
            return true
        }

        override fun onLongPress(e: MotionEvent) {
            pagePressTracker.cancel()
        }

        override fun onScroll(e1: MotionEvent?, e2: MotionEvent, dx: Float, dy: Float): Boolean {
            pagePressTracker.cancel()
            if (isBookMode && bookSwipeAction == BookTurnPolicy.SwipeAction.TURN) {
                dragBookSwipe(e2.x - (e1?.x ?: bookSwipeDownX))
                return true
            }
            panX += dx
            panY += dy
            constrainPan()
            invalidate()
            notifyPageChange()
            return true
        }

        override fun onFling(e1: MotionEvent?, e2: MotionEvent, vx: Float, vy: Float): Boolean {
            if (isBookMode && bookSwipeAction == BookTurnPolicy.SwipeAction.TURN) {
                // Picked up when the finger lifts, in releaseBookSwipe.
                bookSwipeVelocityX = vx
                return true
            }
            scroller.fling(
                panX.toInt(),
                panY.toInt(),
                -vx.toInt(),
                -vy.toInt(),
                0,
                maxOf(0, (contentWidth * currentScale - width).toInt()),
                0,
                maxOf(0, (totalHeight * currentScale - height).toInt())
            )
            invalidate()
            return true
        }

        override fun onDoubleTap(e: MotionEvent): Boolean {
            pagePressTracker.cancel()
            // In book mode the first tap on an edge has already turned the page, so
            // the second is swallowed: a double-tap zooms only in the middle region.
            if (isBookMode && !BookTurnPolicy.doubleTapZooms(bookEdgeTapTurn(e))) {
                return true
            }
            val targetScale = if (currentScale > minScale * 1.5f) minScale else minScale * 2.5f
            val oldScale = currentScale
            currentScale = targetScale
            val ratio = currentScale / oldScale
            panX = (panX + e.x) * ratio - e.x
            panY = (panY + e.y) * ratio - e.y
            constrainPan()
            invalidate()
            notifyPageChange()
            return true
        }
    }
}
