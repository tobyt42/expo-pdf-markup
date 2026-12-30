package dev.terhoeven.expopdfmarkup

import expo.modules.kotlin.Promise
import expo.modules.kotlin.functions.Queues
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import expo.modules.kotlin.records.Field
import expo.modules.kotlin.records.Record

// android.graphics.Color.parseColor does not support "transparent" or CSS color functions.
// This helper handles those cases and returns null for unrecognised values (falls back to default).
internal fun parseColorString(color: String): Int? {
    val trimmed = color.trim()

    if (trimmed.equals("transparent", ignoreCase = true)) {
        return android.graphics.Color.TRANSPARENT
    }

    // Handle rgb(r, g, b) and rgba(r, g, b, a)
    val rgbMatch = Regex(
        """^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*([\d.]+))?\s*\)$""",
        RegexOption.IGNORE_CASE
    ).matchEntire(trimmed)
    if (rgbMatch != null) {
        val r = rgbMatch.groupValues[1].toIntOrNull()?.coerceIn(0, 255) ?: return null
        val g = rgbMatch.groupValues[2].toIntOrNull()?.coerceIn(0, 255) ?: return null
        val b = rgbMatch.groupValues[3].toIntOrNull()?.coerceIn(0, 255) ?: return null
        val aStr = rgbMatch.groupValues[4]
        val a = if (aStr.isEmpty()) {
            255
        } else {
            (
                (aStr.toFloatOrNull() ?: 1f).coerceIn(
                    0f,
                    1f
                ) * 255
                ).toInt()
        }
        return (a shl 24) or (r shl 16) or (g shl 8) or b
    }

    return try {
        android.graphics.Color.parseColor(trimmed)
    } catch (_: IllegalArgumentException) {
        null
    }
}

internal class PositionPointRecord : Record {
    @Field
    val x: Float = Float.NaN

    @Field
    val y: Float = Float.NaN

    fun toPoint() = AnnotationPoint(x, y)
}

internal class ShowPointRecord : Record {
    @Field
    val page: Double = -1.0

    @Field
    val point: PositionPointRecord = PositionPointRecord()

    @Field
    val topInset: Float = 0f

    @Field
    val animated: Boolean = false
}

internal class ViewPositionRecord : Record {
    @Field
    val page: Double = -1.0

    @Field
    val point: PositionPointRecord = PositionPointRecord()

    @Field
    val zoom: Float = 1f
}

internal class RestorePositionOptionsRecord : Record {
    @Field
    val animated: Boolean = false
}

private fun Double.toPageIndex(): Int = if (toInt().toDouble() == this) toInt() else -1

class ExpoPdfMarkupModule : Module() {
    // A view can be removed between a ref call in JavaScript and the main-queue invocation.
    private fun findPositionView(tag: Int): ExpoPdfMarkupView? =
        runCatching { appContext.findView<ExpoPdfMarkupView>(tag) }.getOrNull()

    override fun definition() = ModuleDefinition {
        Name("ExpoPdfMarkup")

        AsyncFunction("provideTextInput") { viewTag: Int, text: String? ->
            val view = appContext.findView<ExpoPdfMarkupView>(viewTag)
            view?.provideTextInput(text)
        }

        AsyncFunction("showPoint") { viewTag: Int, options: ShowPointRecord, promise: Promise ->
            val view = findPositionView(viewTag)
            if (view == null) {
                promise.resolve(false)
            } else {
                view.showPoint(
                    options.page.toPageIndex(),
                    options.point.toPoint(),
                    options.topInset,
                    options.animated,
                    promise::resolve
                )
            }
        }.runOnQueue(Queues.MAIN)

        AsyncFunction("getPosition") { viewTag: Int ->
            findPositionView(viewTag)?.getPosition()?.toMap()
        }.runOnQueue(Queues.MAIN)

        AsyncFunction("restorePosition") {
                viewTag: Int,
                position: ViewPositionRecord,
                options: RestorePositionOptionsRecord,
                promise: Promise
            ->
            val view = findPositionView(viewTag)
            if (view == null) {
                promise.resolve(false)
            } else {
                view.restorePosition(
                    ViewPosition(
                        position.page.toPageIndex(),
                        position.point.toPoint(),
                        position.zoom
                    ),
                    options.animated,
                    promise::resolve
                )
            }
        }.runOnQueue(Queues.MAIN)

        AsyncFunction("pulseMarker") { viewTag: Int, id: String ->
            findPositionView(viewTag)?.pulseMarker(id)
        }.runOnQueue(Queues.MAIN)

        View(ExpoPdfMarkupView::class) {
            Prop("source") { view: ExpoPdfMarkupView, source: String ->
                view.loadPdf(source)
            }

            Prop("page") { view: ExpoPdfMarkupView, page: Int ->
                view.goToPage(page)
            }

            Prop("backgroundColor") { view: ExpoPdfMarkupView, color: String? ->
                view.setPageBackgroundColor(color?.let { parseColorString(it) })
            }

            Prop("darkPages") { view: ExpoPdfMarkupView, enabled: Boolean? ->
                view.setDarkPages(enabled)
            }

            Prop("annotations") { view: ExpoPdfMarkupView, json: String? ->
                view.loadAnnotations(json)
            }

            Prop("markers") { view: ExpoPdfMarkupView, json: String? ->
                view.loadMarkers(json)
            }

            Prop("readOnlyAnnotations") { view: ExpoPdfMarkupView, json: String? ->
                view.loadReadOnlyAnnotations(json)
            }

            Prop("readOnlyAnnotationsOpacity") { view: ExpoPdfMarkupView, opacity: Double? ->
                view.setReadOnlyAnnotationsOpacity(opacity)
            }

            Prop("displayMode") { view: ExpoPdfMarkupView, mode: String? ->
                view.setDisplayMode(mode)
            }

            Prop("edgeTapsTurnPages") { view: ExpoPdfMarkupView, enabled: Boolean? ->
                view.setEdgeTapsTurnPages(enabled)
            }

            Prop("annotationMode") { view: ExpoPdfMarkupView, mode: String? ->
                view.setAnnotationMode(mode)
            }

            Prop("annotationColor") { view: ExpoPdfMarkupView, color: String? ->
                view.setAnnotationColor(color)
            }

            Prop("annotationLineWidth") { view: ExpoPdfMarkupView, width: Double? ->
                view.setAnnotationLineWidth(width)
            }

            Prop("annotationFontFamily") { view: ExpoPdfMarkupView, font: String? ->
                view.setAnnotationFontFamily(font)
            }

            Prop("stampText") { view: ExpoPdfMarkupView, value: String? ->
                view.setStampText(value)
            }

            Prop("stampSize") { view: ExpoPdfMarkupView, value: Double? ->
                view.setStampSize(value)
            }

            Prop("useJsTextDialog") { view: ExpoPdfMarkupView, use: Boolean? ->
                view.useJsTextDialog = use ?: false
            }

            Prop("inkPointFormat") { view: ExpoPdfMarkupView, format: String? ->
                view.inkPointFormat = InkPointFormat.fromProp(format)
            }

            Events(
                "onPageChanged",
                "onPagePress",
                "onMarkerPress",
                "onMarkerMoved",
                "onLoadComplete",
                "onError",
                "onAnnotationsChanged",
                "onTextInputRequested"
            )
        }
    }
}
