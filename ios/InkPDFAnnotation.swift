import PDFKit
import UIKit

/// Ink as PDFKit holds it: a standard `.ink` annotation, so serialization, hit-testing,
/// eraser, move and outlines keep reading `paths`, `bounds`, `color` and `border`.
///
/// What changes is where it appears on screen. PDFKit draws every annotation of a page into
/// one page-sized bitmap and, on devices, stops redrawing that bitmap once zoomed in, so ink
/// stays at fitted-zoom resolution. Where page overlays exist (iOS 16+), `InkPageOverlayView`
/// draws ink in tiles instead, and this class leaves PDFKit's live view out. Every other
/// context (thumbnails, page rendering) still gets PDFKit's own ink drawing.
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
    if InkPageOverlayView.drawsLiveInk, Self.isLiveViewContext(context) { return }
    super.draw(with: box, in: context)
  }

  /// PDFKit draws its live annotation layer into a Core Animation backing-store context, and
  /// thumbnails and page images into bitmap contexts. CoreGraphics has no public getter for
  /// a context's type, so this reads it from the context's description
  /// (`<CGContext 0x…> (kCGContextTypeCoreAnimation…)`). If that ever stops matching, ink is
  /// drawn twice in the same place rather than lost; `InkSharpnessTests` checks for that.
  static func isLiveViewContext(_ context: CGContext) -> Bool {
    String(describing: context).contains("CoreAnimation")
  }

  /// The strokes in native page coordinates (unrotated, crop origin included), for drawing
  /// outside PDFKit. PDFKit's paths are local to the annotation rectangle.
  func pageStrokes() -> InkPageOverlayView.Stroke? {
    guard shouldDisplay, let paths, !paths.isEmpty else { return nil }
    let toPage = CGAffineTransform(translationX: bounds.minX, y: bounds.minY)
    let path = CGMutablePath()
    for bezier in paths {
      path.addPath(bezier.cgPath, transform: toPage)
    }
    return InkPageOverlayView.Stroke(path: path, color: color.cgColor, lineWidth: border?.lineWidth ?? 2)
  }
}

/// Draws a page's ink above the page in tiles: small layers that cover only the part of the
/// page on screen, rasterized at the current zoom. No bitmap is larger than a tile, and
/// tiles are drawn on the main thread when Core Animation displays them, so ink doesn't
/// wait for background threads that PDFKit's own page work may be holding.
final class InkPageOverlayView: UIView {
  struct Stroke {
    let path: CGPath
    let color: CGColor
    let lineWidth: CGFloat
  }

  /// Whether a live view draws ink through page overlays instead of PDFKit's annotation layer.
  static var drawsLiveInk: Bool {
    if #available(iOS 16.0, *) { true } else { false }
  }

  /// Tile edge in pixels. Far below the size at which devices stop redrawing a layer.
  static let tilePixels: CGFloat = 512

  private weak var page: PDFPage?
  private var reloadScheduled = false
  private let painter = InkTilePainter()
  private var tiles: [InkTileKey: CALayer] = [:]
  private var tileScale: CGFloat = 0
  private var observations: [NSKeyValueObservation] = []
  private weak var observedPDFView: PDFView?

  /// The tile layers currently on the page, for tests and diagnostics.
  var tileLayers: [CALayer] {
    Array(tiles.values)
  }

  init(page: PDFPage) {
    self.page = page
    super.init(frame: .zero)
    isOpaque = false
    backgroundColor = .clear
    isUserInteractionEnabled = false
    NotificationCenter.default.addObserver(self, selector: #selector(inkPageDidChange(_:)),
                                           name: InkPDFAnnotation.pageDidChangeNotification, object: nil)
    reload()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  /// Re-reads the page's ink. Call on the main thread after ink changes outside of
  /// `addAnnotation` / `removeAnnotation`.
  func reload() {
    if let page {
      painter.strokes = page.annotations.compactMap { ($0 as? InkPDFAnnotation)?.pageStrokes() }
      painter.pageBox = page.bounds(for: .cropBox)
    } else {
      painter.strokes = []
    }
    painter.overlaySize = bounds.size
    tiles.values.forEach { $0.setNeedsDisplay() }
    updateTiles()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if painter.overlaySize != bounds.size {
      painter.overlaySize = bounds.size
      tiles.values.forEach { $0.removeFromSuperlayer() }
      tiles.removeAll()
    }
    updateTiles()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    observeViewport()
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

  /// Keeps tiles over the on-screen part of the page, at the current zoom.
  func updateTiles() {
    guard let window, !isHidden, bounds.width > 0, bounds.height > 0, !painter.strokes.isEmpty else {
      tiles.values.forEach { $0.removeFromSuperlayer() }
      tiles.removeAll()
      return
    }
    // Pixels per point of this view: screen scale x the zoom between this view and the window.
    let toWindow = convert(CGRect(x: 0, y: 0, width: 1, height: 1), to: window)
    let pixelsPerPoint = window.screen.scale * max(toWindow.width, toWindow.height)
    guard pixelsPerPoint > 0 else { return }
    // Rasterize at the next power of two above the needed scale, so small zoom steps
    // reuse tiles and the ink is never drawn coarser than the screen shows it.
    let scale = pow(2, ceil(log2(pixelsPerPoint)))
    if scale != tileScale {
      tileScale = scale
      tiles.values.forEach { $0.removeFromSuperlayer() }
      tiles.removeAll()
    }
    let side = Self.tilePixels / scale
    let visible = convert(window.bounds, from: window).intersection(bounds)
    guard !visible.isNull, !visible.isEmpty else {
      tiles.values.forEach { $0.removeFromSuperlayer() }
      tiles.removeAll()
      return
    }
    let columns = Int(floor(visible.minX / side)) ... Int(floor((visible.maxX - 0.001) / side))
    let rows = Int(floor(visible.minY / side)) ... Int(floor((visible.maxY - 0.001) / side))
    var wanted = Set<InkTileKey>()
    for row in rows {
      for column in columns {
        wanted.insert(InkTileKey(column: column, row: row))
      }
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
  var strokes: [InkPageOverlayView.Stroke] = []
  /// The page's crop box in native page points. PDFKit sizes a page's overlay view to the
  /// unrotated crop box, with y down, and turns the view itself for the page's rotation, so
  /// the overlay's own coordinates are the crop box flipped and scaled, in every display mode.
  var pageBox: CGRect = .zero
  /// Size of the overlay view the tiles sit in.
  var overlaySize: CGSize = .zero

  func action(for _: CALayer, forKey _: String) -> CAAction? {
    NSNull()
  }

  func draw(_ layer: CALayer, in context: CGContext) {
    guard !strokes.isEmpty, pageBox.width > 0, pageBox.height > 0 else { return }
    // Native page coordinates are y-up within the crop box; the overlay is y-down from the
    // crop box's top-left corner.
    context.saveGState()
    context.translateBy(x: -layer.frame.minX, y: -layer.frame.minY)
    context.scaleBy(x: overlaySize.width / pageBox.width, y: -overlaySize.height / pageBox.height)
    context.translateBy(x: -pageBox.minX, y: -pageBox.maxY)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for stroke in strokes {
      context.addPath(stroke.path)
      context.setStrokeColor(stroke.color)
      context.setLineWidth(stroke.lineWidth)
      context.strokePath()
    }
    context.restoreGState()
  }
}

@available(iOS 16.0, *)
final class InkOverlayProvider: NSObject, PDFPageOverlayViewProvider {
  private let overlays = NSHashTable<InkPageOverlayView>.weakObjects()

  func pdfView(_: PDFView, overlayViewFor page: PDFPage) -> UIView? {
    let overlay = InkPageOverlayView(page: page)
    overlays.add(overlay)
    return overlay
  }

  func pdfView(_: PDFView, willDisplayOverlayView overlayView: UIView, for _: PDFPage) {
    (overlayView as? InkPageOverlayView)?.reload()
  }

  func pdfView(_: PDFView, willEndDisplayingOverlayView overlayView: UIView, for _: PDFPage) {
    overlays.remove(overlayView as? InkPageOverlayView)
  }

  func reloadAll() {
    overlays.allObjects.forEach { $0.reload() }
  }
}
