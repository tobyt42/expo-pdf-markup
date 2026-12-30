package dev.terhoeven.expopdfmarkup

import android.content.Context
import android.content.res.AssetManager
import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface

object AnnotationRenderer {

    fun drawAnnotations(
        canvas: Canvas,
        annotations: List<AnnotationModel>,
        pageIndex: Int,
        pageYOffset: Float,
        renderScale: Float,
        pageHeight: Int,
        context: Context,
        opacity: Float = 1f,
        darkPages: Boolean = false
    ) {
        if (opacity == 0f) return
        for (annotation in annotations) {
            if (annotation.page != pageIndex) continue
            when (annotation.type) {
                "ink" -> drawInk(
                    canvas,
                    annotation,
                    pageYOffset,
                    renderScale,
                    pageHeight,
                    opacity,
                    darkPages
                )

                "highlight" -> drawHighlight(
                    canvas,
                    annotation,
                    pageYOffset,
                    renderScale,
                    pageHeight,
                    opacity,
                    darkPages
                )

                "underline" -> drawUnderline(
                    canvas,
                    annotation,
                    pageYOffset,
                    renderScale,
                    pageHeight,
                    opacity,
                    darkPages
                )

                "freeText", "text" -> drawFreeText(
                    canvas,
                    annotation,
                    pageYOffset,
                    renderScale,
                    pageHeight,
                    context,
                    opacity,
                    darkPages
                )

                "stamp" -> drawStamp(
                    canvas,
                    annotation,
                    pageYOffset,
                    renderScale,
                    pageHeight,
                    opacity,
                    darkPages
                )
            }
        }
    }

    fun drawEditingAffordances(
        canvas: Canvas,
        annotations: List<AnnotationModel>,
        pageIndex: Int,
        pageYOffset: Float,
        renderScale: Float,
        pageHeight: Int,
        currentScale: Float
    ) {
        val paint = Paint().apply {
            color = 0xFF0A84FF.toInt()
            strokeWidth = 2f / currentScale
            style = Paint.Style.STROKE
            isAntiAlias = true
            pathEffect = DashPathEffect(floatArrayOf(10f / currentScale, 6f / currentScale), 0f)
        }

        for (annotation in annotations) {
            if (annotation.page != pageIndex) continue
            val bounds = AnnotationGeometry.outlineBounds(annotation) ?: continue
            val left = bounds.x * renderScale
            val top = (pageHeight - bounds.y - bounds.height) * renderScale + pageYOffset
            val right = left + bounds.width * renderScale
            val bottom = top + bounds.height * renderScale
            canvas.drawRect(left, top, right, bottom, paint)
        }
    }

    private fun fadedAlpha(alpha: Int, opacity: Float): Int = (alpha * opacity).toInt()

    private fun drawInk(
        canvas: Canvas,
        annotation: AnnotationModel,
        pageYOffset: Float,
        renderScale: Float,
        pageHeight: Int,
        opacity: Float,
        darkPages: Boolean
    ) {
        val paths = annotation.paths ?: return
        val paint = Paint().apply {
            color = DarkPageColors.annotationPaint(annotation.color, darkPages)
            alpha = fadedAlpha(alpha, opacity)
            strokeWidth = (annotation.lineWidth ?: 2f) * renderScale
            style = Paint.Style.STROKE
            isAntiAlias = true
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        for (stroke in paths) {
            if (stroke.isEmpty()) continue
            val path = Path()
            for ((i, pt) in stroke.withIndex()) {
                val cx = pt.x * renderScale
                val cy = (pageHeight - pt.y) * renderScale + pageYOffset
                if (i == 0) path.moveTo(cx, cy) else path.lineTo(cx, cy)
            }
            canvas.drawPath(path, paint)
        }
    }

    private fun drawHighlight(
        canvas: Canvas,
        annotation: AnnotationModel,
        pageYOffset: Float,
        renderScale: Float,
        pageHeight: Int,
        opacity: Float,
        darkPages: Boolean
    ) {
        val bounds = annotation.bounds ?: return
        val alpha = annotation.alpha ?: 0.5f
        val color = DarkPageColors.annotationPaint(annotation.color, darkPages)
        val paint = Paint().apply {
            this.color = color
            this.alpha =
                fadedAlpha(
                    DarkPageColors.markupAlpha(color, (alpha * 255).toInt(), darkPages),
                    opacity
                )
            style = Paint.Style.FILL
            isAntiAlias = true
        }
        val left = bounds.x * renderScale
        val top = (pageHeight - bounds.y - bounds.height) * renderScale + pageYOffset
        val right = left + bounds.width * renderScale
        val bottom = top + bounds.height * renderScale
        canvas.drawRect(left, top, right, bottom, paint)
    }

    private fun drawUnderline(
        canvas: Canvas,
        annotation: AnnotationModel,
        pageYOffset: Float,
        renderScale: Float,
        pageHeight: Int,
        opacity: Float,
        darkPages: Boolean
    ) {
        val bounds = annotation.bounds ?: return
        val paint = Paint().apply {
            color = DarkPageColors.annotationPaint(annotation.color, darkPages)
            alpha = fadedAlpha(alpha, opacity)
            strokeWidth = 1f * renderScale
            style = Paint.Style.STROKE
            isAntiAlias = true
        }
        val left = bounds.x * renderScale
        val bottom = (pageHeight - bounds.y) * renderScale + pageYOffset
        val right = left + bounds.width * renderScale
        canvas.drawLine(left, bottom, right, bottom, paint)
    }

    private fun drawFreeText(
        canvas: Canvas,
        annotation: AnnotationModel,
        pageYOffset: Float,
        renderScale: Float,
        pageHeight: Int,
        context: Context,
        opacity: Float,
        darkPages: Boolean
    ) {
        val bounds = annotation.bounds ?: return
        val text = annotation.contents ?: return
        val paint = Paint().apply {
            color = DarkPageColors.annotationPaint(annotation.color, darkPages)
            alpha = fadedAlpha(alpha, opacity)
            textSize = (annotation.fontSize ?: 16f) * renderScale
            typeface = resolveTypeface(context, annotation.fontFamily)
            isAntiAlias = true
        }
        val left = bounds.x * renderScale
        val top = (pageHeight - bounds.y - bounds.height) * renderScale + pageYOffset
        canvas.drawText(text, left, top + paint.textSize, paint)
    }

    private fun drawStamp(
        canvas: Canvas,
        annotation: AnnotationModel,
        pageYOffset: Float,
        renderScale: Float,
        pageHeight: Int,
        opacity: Float,
        darkPages: Boolean
    ) {
        val bounds = annotation.bounds ?: return
        val text = annotation.text ?: return
        val left = bounds.x * renderScale
        val top = (pageHeight - bounds.y - bounds.height) * renderScale + pageYOffset
        val right = left + bounds.width * renderScale
        val bottom = top + bounds.height * renderScale
        val rect = RectF(left, top, right, bottom)

        val paint = Paint().apply {
            color = DarkPageColors.annotationPaint(annotation.color, darkPages)
            alpha = fadedAlpha(alpha, opacity)
            textSize = rect.height() * 0.7f
            textAlign = Paint.Align.CENTER
            isAntiAlias = true
        }
        // Paint has no built-in middle-baseline; offset by (ascent + descent) / 2 to
        // vertically center the glyph within rect.
        val baselineY = rect.centerY() - (paint.descent() + paint.ascent()) / 2f
        canvas.drawText(text, rect.centerX(), baselineY, paint)
    }

    /** Resolve a typeface the same way React Native text does when available, so
     *  expo-font loaded families are measured and rendered consistently with the
     *  rest of the app. */
    fun resolveTypeface(context: Context, fontFamily: String?): Typeface {
        if (fontFamily == null) return Typeface.DEFAULT
        return resolveReactTypeface(fontFamily, context.assets)
            ?: try {
                Typeface.createFromAsset(context.assets, "fonts/$fontFamily.ttf")
            } catch (_: Exception) {
                Typeface.create(fontFamily, Typeface.NORMAL)
            }
    }

    private fun resolveReactTypeface(fontFamily: String, assetManager: AssetManager): Typeface? {
        val managerClasses = listOf(
            "com.facebook.react.common.assets.ReactFontManager",
            "com.facebook.react.views.text.ReactFontManager"
        )

        for (className in managerClasses) {
            try {
                val managerClass = Class.forName(className)
                val getInstance = managerClass.getMethod("getInstance")
                val manager = getInstance.invoke(null)
                val getTypeface = managerClass.getMethod(
                    "getTypeface",
                    String::class.java,
                    Int::class.javaPrimitiveType,
                    AssetManager::class.java
                )
                return getTypeface.invoke(
                    manager,
                    fontFamily,
                    Typeface.NORMAL,
                    assetManager
                ) as? Typeface
            } catch (_: Exception) {
                continue
            }
        }

        return null
    }
}
