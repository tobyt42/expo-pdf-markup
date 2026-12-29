package dev.terhoeven.expopdfmarkup

import org.json.JSONObject

/** Host-owned marks, deliberately stored apart from the editable and read-only annotation sets. */
internal data class Marker(
    val id: String,
    val page: Int,
    val point: AnnotationPoint,
    val color: String,
    val outlined: Boolean = false,
    val size: Float = 28f,
    val icon: String? = null,
    val text: String? = null,
    val label: String? = null,
    val opacity: Float = 1f,
    val selected: Boolean = false,
    val pressable: Boolean = false,
    val movable: Boolean = false,
    val accessibilityLabel: String? = null
)

internal class MarkerLayer {
    private var jsonValue: String? = null
    private var original = emptyList<Marker>()
    private var current = emptyList<Marker>()
    private var active: Marker? = null
    private var start: AnnotationPoint? = null
    private var preview: Marker? = null

    val activePage: Int? get() = active?.page
    val isMoving: Boolean get() = preview != null

    fun load(json: String?) {
        if (json == jsonValue) return
        jsonValue = json
        original = parseMarkers(json)
        reset()
    }

    fun reset() {
        current = original
        cancel()
    }

    fun markers(pageCount: Int): List<Marker> = current.filter {
        it.page in 0 until pageCount
    }.map {
        preview?.takeIf { moved -> moved.id == it.id } ?: it
    }

    fun begin(marker: Marker, touch: AnnotationPoint) {
        active = marker
        start = touch
        preview = null
    }

    fun drag(
        touch: AnnotationPoint,
        passedSlop: Boolean,
        pageWidth: Float,
        pageHeight: Float
    ): MarkerDragAction {
        val marker = active ?: return MarkerDragAction.PASS_THROUGH
        val origin = start ?: return MarkerDragAction.PASS_THROUGH
        if (!passedSlop && preview == null) return MarkerDragAction.PENDING
        if (!marker.movable) {
            cancel()
            return MarkerDragAction.PASS_THROUGH
        }
        preview = marker.copy(
            point = AnnotationPoint(
                (marker.point.x + touch.x - origin.x).coerceIn(0f, pageWidth),
                (marker.point.y + touch.y - origin.y).coerceIn(0f, pageHeight)
            )
        )
        return MarkerDragAction.MOVING
    }

    fun finish(isTap: Boolean = true): MarkerGestureResult? {
        val marker = active ?: return null
        val moved = preview
        cancel()
        if (moved != null) {
            current = current.map { if (it.id == moved.id) moved else it }
            return MarkerGestureResult.Moved(moved.id, moved.page, moved.point)
        }
        return if (!marker.pressable) {
            MarkerGestureResult.PassThrough
        } else if (isTap) {
            MarkerGestureResult.Pressed(marker.id)
        } else {
            null
        }
    }

    fun cancel() {
        active = null
        start = null
        preview = null
    }
}

internal enum class MarkerDragAction { PENDING, MOVING, PASS_THROUGH }

internal sealed interface MarkerGestureResult {
    data object PassThrough : MarkerGestureResult
    data class Pressed(val id: String) : MarkerGestureResult
    data class Moved(val id: String, val page: Int, val point: AnnotationPoint) :
        MarkerGestureResult
}

private fun parseMarkers(json: String?): List<Marker> {
    if (json.isNullOrEmpty()) return emptyList()
    val list = runCatching { JSONObject(json) }.getOrNull() ?: return emptyList()
    if ((list.opt("version") as? Number)?.toDouble() != 1.0) return emptyList()
    val entries = list.optJSONArray("markers") ?: return emptyList()
    val byId = linkedMapOf<String, Marker>()
    for (i in 0 until entries.length()) {
        val entry = entries.optJSONObject(i) ?: continue
        val marker = parseMarker(entry) ?: continue
        byId[marker.id] = marker
    }
    return byId.values.toList()
}

private fun parseMarker(entry: JSONObject): Marker? {
    val id = entry.string("id")?.takeIf { it.isNotEmpty() } ?: return null
    val pageNumber = (entry.opt("page") as? Number)?.toDouble() ?: return null
    val page = pageNumber.toInt()
    if (page < 0 || page.toDouble() != pageNumber) return null
    val color = entry.string("color")?.takeIf { it.isNotEmpty() } ?: return null
    val point = entry.optJSONObject("point") ?: return null
    val x = point.number("x") ?: return null
    val y = point.number("y") ?: return null
    val text = entry.string("text")?.let {
        it.substring(0, it.offsetByCodePoints(0, minOf(3, it.codePointCount(0, it.length))))
    }
    return Marker(
        id = id,
        page = page,
        point = AnnotationPoint(x, y),
        color = color,
        outlined = entry.string("variant") == "outlined",
        size = entry.number("size")?.takeIf { it > 0f } ?: 28f,
        icon = entry.string("icon")?.takeIf { it in setOf("arrow-back", "arrow-forward", "flag") },
        text = text,
        label = entry.string("label"),
        opacity = entry.number("opacity")?.coerceIn(0f, 1f) ?: 1f,
        selected = entry.opt("selected") == true,
        pressable = entry.opt("pressable") == true,
        movable = entry.opt("movable") == true,
        accessibilityLabel = entry.string("accessibilityLabel")
    )
}

private fun JSONObject.string(key: String) = opt(key) as? String

private fun JSONObject.number(key: String) = (opt(key) as? Number)?.toFloat()?.takeIf {
    it.isFinite()
}

/** Placement in view pixels, shared by drawing, hit testing and accessibility. */
internal data class MarkerPlacement(
    val marker: Marker,
    val center: AnnotationPoint,
    val scale: Float,
    val labelBounds: AnnotationBounds?,
    val labelText: String? = null
) {
    val radius: Float get() = marker.size * scale / 2f

    fun circleBounds(density: Float): AnnotationBounds {
        val half = maxOf(radius, 22f * density)
        return AnnotationBounds(center.x - half, center.y - half, 2 * half, 2 * half)
    }

    fun accessibilityBounds(density: Float): AnnotationBounds {
        val circle = circleBounds(density)
        val label = labelBounds ?: return circle
        val left = minOf(circle.x, label.x)
        val top = minOf(circle.y, label.y)
        return AnnotationBounds(
            left,
            top,
            maxOf(circle.x + circle.width, label.x + label.width) - left,
            maxOf(circle.y + circle.height, label.y + label.height) - top
        )
    }
}

internal fun hitMarker(
    placements: List<MarkerPlacement>,
    touch: AnnotationPoint,
    density: Float
): MarkerPlacement? = placements.asSequence()
    .filter { it.marker.pressable || it.marker.movable }
    .filter {
        it.circleBounds(density).contains(touch) ||
            it.labelBounds?.contains(touch) == true
    }
    .minByOrNull {
        val dx = touch.x - it.center.x
        val dy = touch.y - it.center.y
        dx * dx + dy * dy
    }
