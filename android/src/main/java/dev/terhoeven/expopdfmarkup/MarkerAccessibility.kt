package dev.terhoeven.expopdfmarkup

import android.graphics.Rect
import android.os.Bundle
import android.view.View
import android.view.accessibility.AccessibilityEvent
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import androidx.customview.widget.ExploreByTouchHelper
import kotlin.math.ceil
import kotlin.math.floor

/** TalkBack sees the vector markers as virtual children of the drawing view. */
internal class MarkerAccessibility(
    private val host: View,
    private val density: Float,
    private val placements: () -> List<MarkerPlacement>,
    private val press: (String) -> Unit
) : ExploreByTouchHelper(host) {
    private val ids = mutableMapOf<String, Int>()
    private var nextId = 1
    private var previousBounds = emptyList<Pair<String, Rect>>()

    /** Notify the accessibility service when the drawing's virtual nodes have moved. */
    fun viewportChanged(current: List<MarkerPlacement>) {
        val viewport = Rect(0, 0, host.width, host.height)
        val visibleBounds = current.filter {
            it.marker.pressable ||
                !it.marker.accessibilityLabel.isNullOrEmpty()
        }
            .map { it.marker.id to bounds(it) }.filter { Rect.intersects(it.second, viewport) }
        if (visibleBounds == previousBounds) return
        previousBounds = visibleBounds
        invalidateRoot()
    }

    init {
        ViewCompat.setAccessibilityDelegate(host, this)
    }

    private fun visibleMarkers(): List<MarkerPlacement> = placements().filter {
        (it.marker.pressable || !it.marker.accessibilityLabel.isNullOrEmpty()) &&
            bounds(it).let { rect -> Rect.intersects(rect, Rect(0, 0, host.width, host.height)) }
    }.sortedWith(compareBy({ it.marker.page }, { -it.marker.point.y }, { it.marker.point.x }))

    private fun id(marker: Marker) = ids.getOrPut(marker.id) { nextId++ }

    private fun placement(virtualViewId: Int): MarkerPlacement? = visibleMarkers().find {
        id(it.marker) ==
            virtualViewId
    }

    private fun bounds(placement: MarkerPlacement): Rect =
        placement.accessibilityBounds(density).let {
            Rect(
                floor(it.x).toInt(),
                floor(it.y).toInt(),
                ceil(it.x + it.width).toInt(),
                ceil(it.y + it.height).toInt()
            )
        }

    override fun getVirtualViewAt(x: Float, y: Float): Int {
        val markers = visibleMarkers()
        val hit = hitMarker(markers.filter { it.marker.pressable }, AnnotationPoint(x, y), density)
            ?: markers.firstOrNull { bounds(it).contains(x.toInt(), y.toInt()) }
        return hit?.let { id(it.marker) } ?: INVALID_ID
    }

    override fun getVisibleVirtualViews(virtualViewIds: MutableList<Int>) {
        visibleMarkers().forEach { virtualViewIds.add(id(it.marker)) }
    }

    override fun onPopulateNodeForVirtualView(
        virtualViewId: Int,
        node: AccessibilityNodeInfoCompat
    ) {
        val placement = placement(virtualViewId)
        if (placement == null) {
            // TalkBack can query a previously visible child after it has moved offscreen.
            node.contentDescription = ""
            node.setBoundsInParent(Rect(0, 0, 0, 0))
            node.isFocusable = false
            return
        }
        val marker = placement.marker
        node.contentDescription =
            marker.accessibilityLabel ?: marker.label ?: marker.text ?: marker.id
        node.className =
            if (marker.pressable) "android.widget.Button" else "android.widget.TextView"
        node.isClickable = marker.pressable
        node.isFocusable = true
        node.setBoundsInParent(bounds(placement))
        if (marker.pressable) node.addAction(AccessibilityNodeInfoCompat.ACTION_CLICK)
    }

    override fun onPerformActionForVirtualView(
        virtualViewId: Int,
        action: Int,
        arguments: Bundle?
    ): Boolean {
        val marker = placement(virtualViewId)?.marker ?: return false
        if (!marker.pressable || action != AccessibilityNodeInfoCompat.ACTION_CLICK) return false
        press(marker.id)
        sendEventForVirtualView(virtualViewId, AccessibilityEvent.TYPE_VIEW_CLICKED)
        return true
    }
}
