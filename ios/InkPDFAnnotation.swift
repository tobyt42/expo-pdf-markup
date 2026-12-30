import PDFKit
import UIKit

/// Ink as PDFKit holds it: a standard `.ink` annotation, so serialization, hit-testing,
/// eraser, move and outlines keep reading `paths`, `bounds`, `color` and `border`.
///
/// What changes is where it appears on screen. PDFKit draws every annotation of a page into
/// one page-sized bitmap and, depending on the iOS version, keeps that bitmap at low
/// resolution or makes it huge once zoomed in. Where a page has an ink overlay
/// (`InkPageOverlayView`, iOS 16+), the overlay draws its ink in tiles, and this class leaves
/// PDFKit's live view of that page out. Every other context (thumbnails, page rendering, PDF
/// output, pages without an overlay) still gets PDFKit's own ink drawing.
final class InkPDFAnnotation: PDFAnnotation {
  /// Posted on the main thread with the annotation as object when it joins or leaves a page.
  static let pageDidChangeNotification = Notification.Name("ExpoPdfMarkupInkPageDidChange")
  static let previousPageKey = "previousPage"

  override var page: PDFPage? {
    didSet {
      guard page !== oldValue else { return }
      var userInfo: [String: Any] = [:]
      if let oldValue { userInfo[Self.previousPageKey] = oldValue }
      let post = { NotificationCenter.default.post(name: Self.pageDidChangeNotification, object: self,
                                                   userInfo: userInfo) }
      if Thread.isMainThread { post() } else { DispatchQueue.main.async(execute: post) }
    }
  }

  override func draw(with box: PDFDisplayBox, in context: CGContext) {
    // PDFKit calls this on its own background threads.
    if let page, InkOverlayRegistry.shared.hasOverlay(for: page), Self.isLiveViewContext(context) { return }
    super.draw(with: box, in: context)
  }

  /// PDFKit draws its live annotation layer into a Core Animation backing-store context, and
  /// thumbnails and page images into bitmap or PDF contexts. CoreGraphics has no public getter
  /// for a context's type, so this reads it from the context's description
  /// (`<CGContext 0x…> (kCGContextTypeCoreAnimation…)`). It can go wrong both ways:
  /// - If a live view's context stops matching, PDFKit draws the ink as well as the overlay:
  ///   it shows twice in the same place, at PDFKit's resolution underneath. `InkSharpnessTests`
  ///   checks for that.
  /// - If another context starts matching, that context loses the ink on pages that have an
  ///   overlay. Skipping also requires an overlay for the page, so a page without one (no
  ///   overlay provider on its PDFView, or PDFKit not asking for overlays) always gets
  ///   PDFKit's ink.
  static func isLiveViewContext(_ context: CGContext) -> Bool {
    String(describing: context).contains("CoreAnimation")
  }

  /// The strokes in native page coordinates (unrotated, crop origin included), for drawing
  /// outside PDFKit. PDFKit's paths are local to the annotation rectangle.
  func pageStrokes() -> InkStroke? {
    guard shouldDisplay, let paths, !paths.isEmpty else { return nil }
    let toPage = CGAffineTransform(translationX: bounds.minX, y: bounds.minY)
    let path = CGMutablePath()
    for bezier in paths {
      path.addPath(bezier.cgPath, transform: toPage)
    }
    return InkStroke(path: path, color: color.cgColor, lineWidth: border?.lineWidth ?? 2)
  }
}

/// One ink annotation's strokes, ready to draw: a path with its color and line width.
struct InkStroke: Equatable {
  let path: CGPath
  let color: CGColor
  let lineWidth: CGFloat
  /// Everything the stroke can paint, in the path's coordinates: the path's bounds grown by
  /// half the line width (round caps and joins stay inside) plus a point for anti-aliasing.
  let paintedBounds: CGRect

  init(path: CGPath, color: CGColor, lineWidth: CGFloat) {
    self.path = path
    self.color = color
    self.lineWidth = lineWidth
    let reach = lineWidth / 2 + 1
    paintedBounds = path.boundingBoxOfPath.insetBy(dx: -reach, dy: -reach)
  }

  func draw(in context: CGContext) {
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.addPath(path)
    context.setStrokeColor(color)
    context.setLineWidth(lineWidth)
    context.strokePath()
  }

  /// Whether the stroke can paint anything inside `rect` (same coordinates as the path).
  func mayPaint(in rect: CGRect) -> Bool {
    paintedBounds.intersects(rect)
  }
}

/// The pages that currently have an ink overlay installed by PDFKit. `InkPDFAnnotation` skips
/// PDFKit's live drawing only for these pages, so ink never disappears from a page whose
/// overlay doesn't exist (yet, or at all). Written on the main thread, read from PDFKit's
/// drawing threads.
final class InkOverlayRegistry: @unchecked Sendable {
  static let shared = InkOverlayRegistry()

  private struct Entry {
    weak var page: PDFPage?
    var count: Int
  }

  private let lock = NSLock()
  private var entries: [ObjectIdentifier: Entry] = [:]

  func add(_ page: PDFPage) {
    lock.lock()
    defer { lock.unlock() }
    let key = ObjectIdentifier(page)
    if let entry = entries[key], entry.page === page {
      entries[key]?.count += 1
    } else {
      entries[key] = Entry(page: page, count: 1)
    }
  }

  /// Removes one overlay of the page `key` identifies. Takes the identifier, not the page,
  /// so an overlay can unregister after its page is gone.
  func remove(_ key: ObjectIdentifier) {
    lock.lock()
    defer { lock.unlock() }
    guard let entry = entries[key] else { return }
    if entry.count > 1, entry.page != nil {
      entries[key]?.count -= 1
    } else {
      entries[key] = nil
    }
  }

  func hasOverlay(for page: PDFPage) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return entries[ObjectIdentifier(page)]?.page === page
  }
}

/// Draws a page's ink above the page in tiles: small layers that cover only the part of the
/// page on screen that has ink, rasterized at the current zoom. No bitmap is larger than a
/// tile, and tiles are drawn on the main thread when Core Animation displays them, so ink
/// doesn't wait for background threads that PDFKit's own page work may be holding.
final class InkPageOverlayView: UIView {
  /// Tile edge in pixels. Far below the size at which devices stop redrawing a layer.
  static let tilePixels: CGFloat = 512

  private weak var page: PDFPage?
  private let readOnlyLayer: ReadOnlyAnnotationLayer
  private var darkPages: Bool
  private let darkPainter = DarkPagePainter()
  private var darkTiles: [InkTileKey: CALayer] = [:]
  private var hiddenEditableAnnotations: [PDFAnnotation] = []
  private var registeredPage: ObjectIdentifier?
  private var reloadScheduled = false
  private let painter = InkTilePainter()
  /// The strokes `painter` draws, by annotation, to redraw only the tiles a change touches.
  private var strokesByAnnotation: [ObjectIdentifier: InkStroke] = [:]
  private var tiles: [InkTileKey: CALayer] = [:]
  private var tileScale: CGFloat = 0
  private var observations: [NSKeyValueObservation] = []
  private weak var observedPDFView: PDFView?

  /// The tile layers currently on the page, for tests and diagnostics.
  var tileLayers: [CALayer] {
    Array(tiles.values)
  }

  init(page: PDFPage, readOnlyLayer: ReadOnlyAnnotationLayer, darkPages: Bool = false) {
    self.page = page
    self.readOnlyLayer = readOnlyLayer
    self.darkPages = darkPages
    darkPainter.page = page
    super.init(frame: .zero)
    isOpaque = false
    backgroundColor = .clear
    isUserInteractionEnabled = false
    NotificationCenter.default.addObserver(self, selector: #selector(inkPageDidChange(_:)),
                                           name: InkPDFAnnotation.pageDidChangeNotification, object: nil)
    activate()
    reload()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
    if let registeredPage { InkOverlayRegistry.shared.remove(registeredPage) }
    for annotation in hiddenEditableAnnotations {
      _ = readOnlyLayer.restoreNativeAppearance(annotation)
    }
  }

  /// Marks this overlay as drawing its page's ink, so PDFKit's live view leaves it out.
  func activate() {
    guard registeredPage == nil, let page else { return }
    InkOverlayRegistry.shared.add(page)
    registeredPage = ObjectIdentifier(page)
  }

  /// Hands the page's ink back to PDFKit, when PDFKit stops displaying this overlay.
  func deactivate() {
    guard let registeredPage else { return }
    InkOverlayRegistry.shared.remove(registeredPage)
    self.registeredPage = nil
    restoreEditableAnnotations()
  }

  func setDarkPages(_ enabled: Bool) {
    guard darkPages != enabled else { return }
    darkPages = enabled
    if !enabled { removeDarkTiles() }
    reload()
  }

  /// Re-reads the page's ink and redraws the tiles where it changed. Call on the main thread
  /// after ink changes outside of `addAnnotation` / `removeAnnotation`.
  func reload() {
    var strokes: [InkStroke] = []
    var byAnnotation: [ObjectIdentifier: InkStroke] = [:]
    for annotation in page?.annotations ?? [] {
      guard let ink = annotation as? InkPDFAnnotation, var stroke = ink.pageStrokes() else { continue }
      if darkPages {
        let original = ink.value(forAnnotationKey: PDFAnnotationKey(rawValue: "_color")) as? String
        let color = original.map(DarkPageColor.annotationColor) ?? DarkPageColor.lighten(UIColor(cgColor: stroke.color))
        stroke = InkStroke(path: stroke.path, color: color.cgColor, lineWidth: stroke.lineWidth)
      }
      strokes.append(stroke)
      byAnnotation[ObjectIdentifier(ink)] = stroke
    }
    // The area whose drawing changed: strokes that left, arrived or changed. Moving a stroke
    // replaces its annotation on every drag step, so this keeps the other tiles as they are.
    var changed = CGRect.null
    for (key, old) in strokesByAnnotation where byAnnotation[key] != old {
      changed = changed.union(old.paintedBounds)
    }
    for (key, new) in byAnnotation where strokesByAnnotation[key] != new {
      changed = changed.union(new.paintedBounds)
    }
    strokesByAnnotation = byAnnotation
    painter.strokes = strokes
    if reloadAnnotationContent() {
      // The layer contents (including opacity) changed. Repaint existing tiles;
      // updateTiles creates/removes tiles only where the new geometry needs them.
      tiles.values.forEach { $0.setNeedsDisplay() }
    }

    let pageBox = page?.bounds(for: .cropBox) ?? .zero
    if painter.pageBox != pageBox || painter.overlaySize != bounds.size {
      painter.pageBox = pageBox
      painter.overlaySize = bounds.size
      removeAllTiles()
    } else if !changed.isNull {
      let dirty = painter.overlayRect(ofPageRect: changed)
      for tile in tiles.values where tile.frame.intersects(dirty) {
        tile.setNeedsDisplay()
      }
    }
    updateTiles()
  }

  /// Draw other types along with ink on dark pages and pages that have read-only annotations.
  /// This puts the entire editable set above read-only ink without relying on PDFKit's
  /// internal annotation layer hierarchy.
  private func reloadAnnotationContent() -> Bool {
    guard let page, let document = page.document else { return false }
    let pageIndex = document.index(for: page)
    let readOnly = readOnlyLayer.annotationsByPage[pageIndex] ?? []
    guard registeredPage != nil, darkPages || (!readOnly.isEmpty && readOnlyLayer.opacity > 0) else {
      let hadContent = painter.annotationContent != nil
      painter.annotationContent = nil
      restoreEditableAnnotations()
      return hadContent
    }

    let editable = page.annotations.compactMap { annotation -> (PDFAnnotation, AnnotationModel)? in
      guard !(annotation is InkPDFAnnotation), readOnlyLayer.shouldRenderAppearance(annotation),
            let model = AnnotationSerializer.toModel(from: annotation, page: pageIndex) else { return nil }
      return (annotation, model)
    }
    let editableAnnotations = editable.map(\.0)
    let models = editable.map(\.1)
    if models.isEmpty, readOnly.isEmpty || readOnlyLayer.opacity == 0 {
      let hadContent = painter.annotationContent != nil
      painter.annotationContent = nil
      restoreEditableAnnotations()
      return hadContent
    }
    let coordinates = AnnotationCoordinates(page: page)
    if let current = painter.annotationContent,
       current.readOnly == readOnly, current.editable == models, current.darkPages == darkPages,
       current.coordinates.nativeToVisible == coordinates.nativeToVisible,
       current.coordinates.visibleBounds == coordinates.visibleBounds {
      hideEditableAnnotations(editableAnnotations)
      let opacityChanged = current.opacity != readOnlyLayer.opacity
      current.opacity = readOnlyLayer.opacity
      return opacityChanged
    }

    painter.annotationContent = AnnotationOverlayContent(coordinates: coordinates, readOnly: readOnly,
                                                         editable: models, opacity: readOnlyLayer.opacity, darkPages: darkPages)
    if painter.annotationContent != nil {
      hideEditableAnnotations(editableAnnotations)
    } else {
      restoreEditableAnnotations()
    }
    return true
  }

  /// Keep live PDFAnnotations for editing, and suppress only the appearances we draw
  /// in our tiles. Restore any suppressed object exactly when the page leaves this mode.
  private func hideEditableAnnotations(_ annotations: [PDFAnnotation]) {
    let previousIDs = Set(hiddenEditableAnnotations.map(ObjectIdentifier.init))
    let nextIDs = Set(annotations.map(ObjectIdentifier.init))
    let removed = hiddenEditableAnnotations.filter { !nextIDs.contains(ObjectIdentifier($0)) }
    let added = annotations.filter { !previousIDs.contains(ObjectIdentifier($0)) }
    var visibilityChanged = false
    for annotation in removed {
      visibilityChanged = readOnlyLayer.restoreNativeAppearance(annotation) || visibilityChanged
    }
    for annotation in added {
      visibilityChanged = readOnlyLayer.suppressNativeAppearance(annotation) || visibilityChanged
    }
    hiddenEditableAnnotations = annotations
    if visibilityChanged, let page {
      observedPDFView?.annotationsChanged(on: page)
    }
  }

  private func restoreEditableAnnotations() {
    hideEditableAnnotations([])
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if painter.overlaySize != bounds.size {
      painter.overlaySize = bounds.size
      removeAllTiles()
    }
    updateTiles()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    observeViewport()
    if !hiddenEditableAnnotations.isEmpty, let page {
      observedPDFView?.annotationsChanged(on: page)
    }
    updateTiles()
  }

  /// Follows scrolling and zooming of the enclosing PDFView, which move this view without
  /// laying it out again.
  private func observeViewport() {
    var ancestor = superview
    while let view = ancestor, !(view is PDFView) {
      ancestor = view.superview
    }
    let pdfView = ancestor as? PDFView
    guard pdfView !== observedPDFView || observations.isEmpty else { return }
    observations = []
    if let observedPDFView {
      NotificationCenter.default.removeObserver(self, name: .PDFViewScaleChanged, object: observedPDFView)
    }
    observedPDFView = pdfView
    guard let pdfView else { return }
    NotificationCenter.default.addObserver(self, selector: #selector(viewportDidChange),
                                           name: .PDFViewScaleChanged, object: pdfView)
    for scrollView in pdfView.subviews.compactMap({ $0 as? UIScrollView }) {
      observations.append(scrollView.observe(\.contentOffset) { [weak self] _, _ in
        MainActor.assumeIsolated { self?.updateTiles() }
      })
      observations.append(scrollView.observe(\.bounds) { [weak self] _, _ in
        MainActor.assumeIsolated { self?.updateTiles() }
      })
    }
  }

  @objc private func viewportDidChange() {
    updateTiles()
  }

  private func removeAllTiles() {
    tiles.values.forEach { $0.removeFromSuperlayer() }
    tiles.removeAll()
    removeDarkTiles()
  }

  private func removeDarkTiles() {
    darkTiles.values.forEach { $0.removeFromSuperlayer() }
    darkTiles.removeAll()
  }

  /// Keeps tiles over the on-screen part of the page that has ink, at the current zoom.
  ///
  /// Tile memory is bounded by the PDFView's size, whatever the zoom: tiles cover at most the
  /// part of the PDFView this page fills, rounded out to whole tiles, at up to 2^(1/4) (about
  /// 1.19) times the screen's pixels. A tile is at most 512 x 512 px x 4 bytes = 1 MiB. The
  /// worst case, ink everywhere on screen, is about (ceil(W x s / 512) + 1) x
  /// (ceil(H x s / 512) + 1) MiB for a W x H point PDFView at s = 1.19 x the screen scale,
  /// plus a row of tiles for each further page on screen: for example about 32 MiB for a
  /// 402 x 874 pt view on a 3x screen. Tiles without ink aren't created.
  func updateTiles() {
    guard let window, !isHidden, bounds.width > 0, bounds.height > 0, darkPages || painter.hasContent else {
      removeAllTiles()
      return
    }
    // Pixels per point of this view: screen scale x the zoom between this view and the window.
    let toWindow = convert(CGRect(x: 0, y: 0, width: 1, height: 1), to: window)
    let pixelsPerPoint = window.screen.scale * max(toWindow.width, toWindow.height)
    guard pixelsPerPoint > 0 else { return }
    // Rasterize at the next quarter power of two above the needed scale: small zoom steps
    // reuse tiles, the ink is never drawn coarser than the screen shows it, and tiles hold
    // at most 1.19 x the pixels per side (1.41 x the memory) that the screen needs.
    let scale = pow(2, ceil(log2(pixelsPerPoint) * 4) / 4)
    if scale != tileScale {
      tileScale = scale
      removeAllTiles()
    }
    let side = Self.tilePixels / scale
    let viewport = observedPDFView.map { convert($0.bounds, from: $0) } ?? convert(window.bounds, from: window)
    let visible = viewport.intersection(bounds)
    guard !visible.isNull, !visible.isEmpty else {
      removeAllTiles()
      return
    }
    if darkPages {
      darkPainter.pageToOverlay = painter.pageToOverlay
      updateDarkTiles(wanted: tileKeys(in: visible, side: side), scale: scale, side: side)
    }
    var wanted = Set<InkTileKey>()
    for paintedBounds in painter.paintedBounds {
      let area = painter.overlayRect(ofPageRect: paintedBounds).intersection(visible)
      wanted.formUnion(tileKeys(in: area, side: side))
    }
    for (key, tile) in tiles where !wanted.contains(key) {
      tile.removeFromSuperlayer()
      tiles[key] = nil
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for key in wanted where tiles[key] == nil {
      let tile = CALayer()
      tile.delegate = painter
      tile.contentsScale = scale
      tile.isOpaque = false
      tile.needsDisplayOnBoundsChange = false
      tile.frame = CGRect(x: CGFloat(key.column) * side, y: CGFloat(key.row) * side, width: side, height: side)
        .intersection(bounds)
      layer.addSublayer(tile)
      tile.setNeedsDisplay()
      tiles[key] = tile
    }
    CATransaction.commit()
  }

  private func tileKeys(in area: CGRect, side: CGFloat) -> Set<InkTileKey> {
    guard !area.isNull, !area.isEmpty else { return [] }
    var keys = Set<InkTileKey>()
    for row in Int(floor(area.minY / side)) ... Int(floor((area.maxY - 0.001) / side)) {
      for column in Int(floor(area.minX / side)) ... Int(floor((area.maxX - 0.001) / side)) {
        keys.insert(InkTileKey(column: column, row: row))
      }
    }
    return keys
  }

  /// Paper tiles are independently cached, so a mark edit doesn't rerender the PDF.
  private func updateDarkTiles(wanted: Set<InkTileKey>, scale: CGFloat, side: CGFloat) {
    for (key, tile) in darkTiles where !wanted.contains(key) {
      tile.removeFromSuperlayer()
      darkTiles[key] = nil
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for key in wanted where darkTiles[key] == nil {
      let tile = CALayer()
      tile.delegate = darkPainter
      tile.contentsScale = scale
      tile.isOpaque = true
      tile.frame = CGRect(x: CGFloat(key.column) * side, y: CGFloat(key.row) * side, width: side, height: side)
        .intersection(bounds)
      tile.zPosition = -1
      layer.addSublayer(tile)
      tile.setNeedsDisplay()
      darkTiles[key] = tile
    }
    CATransaction.commit()
  }

  @objc private func inkPageDidChange(_ notification: Notification) {
    guard let page else { return }
    let annotation = notification.object as? InkPDFAnnotation
    let previous = notification.userInfo?[InkPDFAnnotation.previousPageKey] as? PDFPage
    guard annotation?.page === page || previous === page, !reloadScheduled else { return }
    // PDFKit sets an annotation's page before it updates `page.annotations`, so read the
    // page once the current change is done; several changes in a row reload once.
    reloadScheduled = true
    DispatchQueue.main.async { [weak self] in
      self?.reloadScheduled = false
      self?.reload()
    }
  }
}

private struct InkTileKey: Hashable {
  let column: Int
  let row: Int
}

/// Draws the overlay's strokes into whichever tile Core Animation displays. Tiles are plain
/// layers displayed on the main thread.
private final class InkTilePainter: NSObject, CALayerDelegate {
  var strokes: [InkStroke] = []
  var annotationContent: AnnotationOverlayContent?

  var hasContent: Bool {
    !strokes.isEmpty || annotationContent != nil
  }

  var paintedBounds: [CGRect] {
    strokes.map(\.paintedBounds) + (annotationContent?.nativeBounds ?? [])
  }

  /// The page's crop box in native page points. PDFKit sizes a page's overlay view to the
  /// unrotated crop box, with y down, and turns the view itself for the page's rotation, so
  /// the overlay's own coordinates are the crop box flipped and scaled, in every display mode.
  var pageBox: CGRect = .zero
  /// Size of the overlay view the tiles sit in.
  var overlaySize: CGSize = .zero

  /// Native page coordinates (y-up within the crop box) to the overlay's (y-down from the
  /// crop box's top-left corner).
  var pageToOverlay: CGAffineTransform {
    guard pageBox.width > 0, pageBox.height > 0 else { return .identity }
    return CGAffineTransform(scaleX: overlaySize.width / pageBox.width, y: -overlaySize.height / pageBox.height)
      .translatedBy(x: -pageBox.minX, y: -pageBox.maxY)
  }

  func overlayRect(ofPageRect rect: CGRect) -> CGRect {
    rect.applying(pageToOverlay)
  }

  func action(for _: CALayer, forKey _: String) -> CAAction? {
    NSNull()
  }

  func draw(_ layer: CALayer, in context: CGContext) {
    guard hasContent, pageBox.width > 0, pageBox.height > 0 else { return }
    let toOverlay = pageToOverlay
    let tileInPage = layer.frame.applying(toOverlay.inverted())
    context.saveGState()
    context.translateBy(x: -layer.frame.minX, y: -layer.frame.minY)
    context.concatenate(toOverlay)
    annotationContent?.draw(in: context, tileInPage: tileInPage)
    for stroke in strokes where stroke.mayPaint(in: tileInPage) {
      stroke.draw(in: context)
    }
    context.restoreGState()
  }
}

@available(iOS 16.0, *)
final class InkOverlayProvider: NSObject, PDFPageOverlayViewProvider {
  private let overlays = NSHashTable<InkPageOverlayView>.weakObjects()
  private let readOnlyLayer: ReadOnlyAnnotationLayer
  private var darkPages = false

  init(readOnlyLayer: ReadOnlyAnnotationLayer) {
    self.readOnlyLayer = readOnlyLayer
  }

  func pdfView(_: PDFView, overlayViewFor page: PDFPage) -> UIView? {
    let overlay = InkPageOverlayView(page: page, readOnlyLayer: readOnlyLayer, darkPages: darkPages)
    overlays.add(overlay)
    return overlay
  }

  func pdfView(_: PDFView, willDisplayOverlayView overlayView: UIView, for _: PDFPage) {
    guard let overlay = overlayView as? InkPageOverlayView else { return }
    overlays.add(overlay)
    overlay.activate()
    overlay.setDarkPages(darkPages)
    overlay.reload()
  }

  func pdfView(_: PDFView, willEndDisplayingOverlayView overlayView: UIView, for _: PDFPage) {
    guard let overlay = overlayView as? InkPageOverlayView else { return }
    overlay.deactivate()
    overlays.remove(overlay)
  }

  func setDarkPages(_ enabled: Bool) {
    darkPages = enabled
    overlays.allObjects.forEach { $0.setDarkPages(enabled) }
  }

  func reloadAll() {
    overlays.allObjects.forEach { $0.reload() }
  }
}
