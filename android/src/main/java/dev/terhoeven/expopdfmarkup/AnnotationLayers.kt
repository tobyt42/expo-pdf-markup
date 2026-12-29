package dev.terhoeven.expopdfmarkup

/** Owns the editable and read-only annotation sets independently of the Android view. */
internal class AnnotationLayers(onChanged: (String) -> Unit, private val onRedraw: () -> Unit) {
    private val emitter = AnnotationsChangeEmitter(onChanged)
    var inkPointFormat: InkPointFormat by emitter::inkPointFormat

    var editable: List<AnnotationModel> = emptyList()
        private set
    var readOnly: List<AnnotationModel> = emptyList()
        private set

    var readOnlyOpacity: Float = 1f
        private set

    fun setReadOnlyOpacity(value: Double?) {
        readOnlyOpacity = (value?.takeUnless { it.isNaN() } ?: 1.0).coerceIn(0.0, 1.0).toFloat()
        onRedraw()
    }

    private data class Move(
        val original: AnnotationModel,
        val start: AnnotationPoint,
        val preview: AnnotationModel = original
    )

    private var move: Move? = null
    val movingPage: Int? get() = move?.original?.page

    val renderedEditable: List<AnnotationModel>
        get() {
            val pending = move ?: return editable
            return editable.map { if (it.id == pending.original.id) pending.preview else it }
        }

    fun loadEditable(json: String?) {
        emitter.annotationsLoaded(json)?.let {
            editable = it
            onRedraw()
        }
    }

    fun loadReadOnly(json: String?) {
        val parsed = json?.let { AnnotationSerializer.deserialize(it)?.annotations }.orEmpty()
        readOnly = try {
            // Validate using the same conversion as the renderer before publishing the layer.
            parsed.forEach { AnnotationSerializer.colorFromHex(it.color) }
            parsed
        } catch (_: NumberFormatException) {
            emptyList()
        }
        onRedraw()
    }

    fun add(annotation: AnnotationModel) {
        commit(editable + annotation)
    }

    fun eraseAt(point: AnnotationPoint, page: Int) {
        val hit = hitEditable(point, page) ?: return
        commit(editable.filter { it.id != hit.id })
    }

    fun beginMove(point: AnnotationPoint, page: Int) {
        val hit = hitEditable(point, page) ?: return
        move = Move(hit, point)
        onRedraw()
    }

    fun previewMove(point: AnnotationPoint, pageWidth: Float, pageHeight: Float) {
        val pending = move ?: return
        val delta = AnnotationGeometry.clampTranslation(
            pending.original,
            point.x - pending.start.x,
            point.y - pending.start.y,
            pageWidth,
            pageHeight
        )
        move =
            pending.copy(preview = AnnotationGeometry.translate(pending.original, delta.x, delta.y))
        onRedraw()
    }

    fun finishMove() {
        val pending = move
        move = null
        if (pending != null && pending.preview != pending.original) {
            commit(editable.map { if (it.id == pending.original.id) pending.preview else it })
        } else {
            onRedraw()
        }
    }

    fun cancelMove() {
        move = null
    }

    fun textTarget(point: AnnotationPoint, page: Int): AnnotationModel? =
        hitEditable(point, page)?.takeIf { it.type == "text" || it.type == "freeText" }

    fun updateText(id: String, buildUpdated: (AnnotationModel) -> AnnotationModel) {
        val existing = editable.find { it.id == id } ?: return
        val updated = buildUpdated(existing)
        commit(editable.map { if (it.id == id) updated else it })
    }

    private fun hitEditable(point: AnnotationPoint, page: Int): AnnotationModel? =
        AnnotationHitTester.hitTest(point, editable, page)

    private fun commit(annotations: List<AnnotationModel>) {
        editable = annotations
        onRedraw()
        emitter.annotationsChanged(editable)
    }
}
