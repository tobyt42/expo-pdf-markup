@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

/// Cross-section of a straight stroke in a rendered image, in device pixels.
struct StrokeProfile {
  /// Median 10–90% coverage rise across the stroke's two edges. A crisp anti-aliased edge
  /// is about one pixel at any zoom; a bitmap stretched by a zoom factor widens with it.
  let edgeWidth: CGFloat
  /// Median full width at half coverage.
  let strokeWidth: CGFloat
  /// Median position of the stroke's centre line across the scan direction, in image pixels.
  let center: CGFloat
  /// Number of scanlines that crossed a full stroke.
  let samples: Int
  /// Highest ink coverage (0...1) anywhere in the region, even where no full stroke was found.
  let peakCoverage: CGFloat
}

/// Measures how sharp a straight stroke renders. Reusable for any ink color on a plain
/// background: coverage is the per-pixel distance from `background` towards `ink`.
enum InkSharpness {
  enum Direction {
    /// The stroke runs horizontally; scan columns (top to bottom) across it.
    case horizontal
    /// The stroke runs vertically; scan rows (left to right) across it.
    case vertical
  }

  /// Measures a straight stroke inside `region` (image pixels, top-left origin). `region`
  /// must contain the stroke's full cross-section with background on both sides, and
  /// nothing else that differs from the background.
  static func measure(
    _ image: CGImage,
    region: CGRect,
    stroke direction: Direction,
    ink: UIColor = .red,
    background: UIColor = .white
  ) throws -> StrokeProfile {
    let pixels = try RGBAImage(image)
    let inkRGB = rgb(ink)
    let backgroundRGB = rgb(background)
    let clipped = region.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard !clipped.isNull else {
      return StrokeProfile(edgeWidth: .nan, strokeWidth: .nan, center: .nan, samples: 0, peakCoverage: 0)
    }

    let (lines, length): (Range<Int>, Range<Int>) = switch direction {
    case .horizontal: (Int(clipped.minX) ..< Int(clipped.maxX), Int(clipped.minY) ..< Int(clipped.maxY))
    case .vertical: (Int(clipped.minY) ..< Int(clipped.maxY), Int(clipped.minX) ..< Int(clipped.maxX))
    }
    var edges: [CGFloat] = []
    var widths: [CGFloat] = []
    var centers: [CGFloat] = []
    var peak: CGFloat = 0
    for line in lines {
      let profile = length.map { position in
        let (x, y) = direction == .horizontal ? (line, position) : (position, line)
        return coverage(pixels.rgb(x: x, y: y), ink: inkRGB, background: backgroundRGB)
      }
      peak = max(peak, profile.max() ?? 0)
      guard let section = crossSection(profile) else { continue }
      edges.append(section.edge)
      widths.append(section.width)
      centers.append(CGFloat(length.lowerBound) + section.center)
    }
    return StrokeProfile(edgeWidth: median(edges), strokeWidth: median(widths), center: median(centers),
                         samples: edges.count, peakCoverage: peak)
  }

  /// Device-pixel snapshot of `view` at the screen's scale (top-left origin).
  @MainActor static func snapshot(_ view: UIView, scale: CGFloat = UIScreen.main.scale) throws -> CGImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    let image = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { _ in
      view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
    }
    return try XCTUnwrap(image.cgImage)
  }

  // MARK: - Private

  private static func crossSection(_ profile: [CGFloat]) -> (edge: CGFloat, width: CGFloat, center: CGFloat)? {
    guard let peak = profile.indices.max(by: { profile[$0] < profile[$1] }), profile[peak] > 0.95,
          profile.first.map({ $0 < 0.05 }) == true, profile.last.map({ $0 < 0.05 }) == true else { return nil }
    func crossing(_ level: CGFloat, from start: Int, step: Int) -> CGFloat? {
      var index = start
      while index - step >= 0, index - step < profile.count {
        let next = index - step
        if profile[next] < level, profile[index] >= level {
          let fraction = (profile[index] - level) / (profile[index] - profile[next])
          return CGFloat(index) - CGFloat(step) * fraction
        }
        index = next
      }
      return nil
    }
    guard let rise10 = crossing(0.1, from: peak, step: 1), let rise90 = crossing(0.9, from: peak, step: 1),
          let rise50 = crossing(0.5, from: peak, step: 1), let fall10 = crossing(0.1, from: peak, step: -1),
          let fall90 = crossing(0.9, from: peak, step: -1),
          let fall50 = crossing(0.5, from: peak, step: -1) else { return nil }
    // +0.5: pixel `i` covers [i, i + 1), so its centre is at i + 0.5.
    return ((rise90 - rise10 + fall10 - fall90) / 2, fall50 - rise50, (rise50 + fall50) / 2 + 0.5)
  }

  private static func coverage(_ pixel: SIMD3<Double>, ink: SIMD3<Double>,
                               background: SIMD3<Double>) -> CGFloat {
    let span = ink - background
    let squared = (span * span).sum()
    guard squared > 0 else { return 0 }
    return CGFloat(min(max(((pixel - background) * span).sum() / squared, 0), 1))
  }

  private static func rgb(_ color: UIColor) -> SIMD3<Double> {
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    return SIMD3(Double(red), Double(green), Double(blue)) * 255
  }

  private static func median(_ values: [CGFloat]) -> CGFloat {
    guard !values.isEmpty else { return .nan }
    let sorted = values.sorted()
    return sorted[sorted.count / 2]
  }
}

/// Pixel size of the layers that hold rendered content (backing stores) under a view.
enum LayerBudget {
  /// Stand-in for the device limit. On a physical 3x device PDFKit stops redrawing its
  /// page-sized annotation bitmap once zoomed in (at about 5000x7100 px for an A4 page), so
  /// ink stays at fitted-zoom resolution. An iOS 26 simulator keeps redrawing it up to about
  /// 16384 px and can't show the failure, so tests assert that no layer drawing ink needs a
  /// backing store larger than this on a side. (An iOS 27 simulator keeps that bitmap at 1x
  /// instead: see `InkLayers.lowResolution`.)
  static let maxBackingStoreSide: CGFloat = 4096

  struct Store: CustomStringConvertible {
    let layer: String
    let pixels: CGSize
    weak var owner: CALayer?
    var longestSide: CGFloat {
      max(pixels.width, pixels.height)
    }

    var description: String {
      "\(layer) \(Int(pixels.width))x\(Int(pixels.height))"
    }
  }

  /// Every backing store in `layer`'s tree: a tiled layer's tile, an image's pixel size, or
  /// otherwise bounds x `contentsScale` for a layer that has contents.
  static func backingStores(in layer: CALayer) -> [Store] {
    var stores: [Store] = []
    let name = "\(type(of: layer))"
    if let tiled = layer as? CATiledLayer {
      stores.append(Store(layer: name, pixels: tiled.tileSize, owner: layer))
    } else if let contents = layer.contents {
      if CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
        let image = contents as! CGImage // swiftlint:disable:this force_cast
        stores.append(Store(layer: name, pixels: CGSize(width: image.width, height: image.height), owner: layer))
      } else {
        stores.append(Store(layer: name, pixels: CGSize(width: layer.bounds.width * layer.contentsScale,
                                                        height: layer.bounds.height * layer.contentsScale),
                            owner: layer))
      }
    }
    for sublayer in layer.sublayers ?? [] {
      stores += backingStores(in: sublayer)
    }
    return stores
  }

  /// Backing stores over `maxBackingStoreSide` under `view`.
  static func oversized(in view: UIView) -> [Store] {
    backingStores(in: view.layer).filter { $0.longestSide > maxBackingStoreSide }
  }

  /// Oversized backing stores that draw the ink seen in `probe` (image pixels of
  /// `harness`'s snapshot): hiding such a layer takes the ink out of the snapshot. A large
  /// layer that only draws other content (such as PDFKit's annotation layer, which stays
  /// page-sized while other annotation types use it) is not reported.
  @MainActor static func oversizedInkLayers(in harness: InkRenderHarness, probe: CGRect,
                                            stroke direction: InkSharpness.Direction) throws -> [Store] {
    var drawing: [Store] = []
    for store in oversized(in: harness.view.pdfView) {
      guard let layer = store.owner else { continue }
      let wasHidden = layer.isHidden
      layer.isHidden = true
      defer { layer.isHidden = wasHidden }
      let image = try InkSharpness.snapshot(harness.view)
      if try InkSharpness.measure(image, region: probe, stroke: direction).peakCoverage < 0.5 {
        drawing.append(store)
      }
    }
    return drawing
  }
}

/// The ink most tests draw: a horizontal 2pt red stroke from x 250 to 450 on a blank,
/// unrotated, uncropped page, where visible (interchange) coordinates equal page coordinates.
enum TestInk {
  static let strokeY: CGFloat = 400
  static let lineWidth: CGFloat = 2

  /// An annotation set holding that stroke at `y`.
  static func json(y: CGFloat = strokeY) -> String {
    var model = AnnotationModel(id: "ink", type: "ink", page: 0, color: "#FF0000", createdAt: 123)
    model.lineWidth = lineWidth
    model.paths = [stride(from: 250, through: 450, by: 10).map { ["x": CGFloat($0), "y": y] }]
    return AnnotationSerializer.serialize(AnnotationsData(annotations: [model]))!
  }

  /// Scanned window across a stroke at `y`: wide enough for its full cross-section plus background.
  static func probe(y: CGFloat = strokeY) -> CGRect {
    CGRect(x: 330, y: y - 6, width: 40, height: 12)
  }
}

/// Opaque RGBA copy of a `CGImage` with top-left-origin pixel access.
struct RGBAImage {
  let width: Int
  let height: Int
  private let bytes: [UInt8]

  init(_ image: CGImage) throws {
    width = image.width
    height = image.height
    let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = try XCTUnwrap(context.data).bindMemory(to: UInt8.self, capacity: width * height * 4)
    bytes = Array(UnsafeBufferPointer(start: pixels, count: width * height * 4))
  }

  func rgb(x: Int, y: Int) -> SIMD3<Double> {
    let offset = (y * width + x) * 4
    return SIMD3(Double(bytes[offset]), Double(bytes[offset + 1]), Double(bytes[offset + 2]))
  }
}

/// Hosts an `ExpoPdfMarkupView` in the test app's window and renders it at a chosen zoom,
/// so a test can measure what the user actually sees in the live PDFView.
@MainActor final class InkRenderHarness {
  let view = ExpoPdfMarkupView(appContext: nil)
  let document: PDFDocument
  private let window: UIWindow

  /// A blank, white, unrotated and uncropped page of `size` points (A4 by default).
  static func blankDocument(size: CGSize = CGSize(width: 595, height: 842)) throws -> PDFDocument {
    let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
      context.beginPage()
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: size))
    }
    return try XCTUnwrap(PDFDocument(data: data))
  }

  /// A blank, white page of `media` points with `crop` as its crop box, turned by `rotation`
  /// degrees clockwise: the visible page differs from the native page in origin and orientation.
  static func blankDocument(media: CGSize, crop: CGRect, rotation: Int) throws -> PDFDocument {
    let document = try blankDocument(size: media)
    let page = try XCTUnwrap(document.page(at: 0))
    page.setBounds(crop, for: .cropBox)
    page.rotation = rotation
    return document
  }

  init(document: PDFDocument) throws {
    self.document = document
    // A window of its own, above anything earlier tests left behind: ink tiles cover only
    // the part of the page on screen, so the harness must be the visible window.
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                              "Native test host window scene must exist")
    window = UIWindow(windowScene: scene)
    window.frame = scene.coordinateSpace.bounds
    window.windowLevel = .alert + 1
    window.rootViewController = UIViewController()
    window.isHidden = false
    let host = try XCTUnwrap(window.rootViewController?.view)
    host.frame = window.bounds
    view.frame = host.bounds
    host.addSubview(view)
    view.pdfView.document = document
    view.layoutIfNeeded()
    view.pdfView.layoutDocumentView()
  }

  func tearDown() {
    view.pdfView.document = nil
    view.removeFromSuperview()
    window.isHidden = true
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
  }

  var fittedScale: CGFloat {
    view.pdfView.scaleFactorForSizeToFit
  }

  /// Zooms to `zoom` × the fitted scale, centers `visiblePoint` (interchange coordinates)
  /// of `page`, lets PDFKit finish redrawing and returns a device-pixel snapshot.
  func render(zoom: CGFloat, centeredOn visiblePoint: CGPoint, page index: Int = 0) throws -> CGImage {
    let page = try XCTUnwrap(document.page(at: index))
    let pdfView = view.pdfView
    pdfView.layoutDocumentView()
    pdfView.go(to: page)
    // Zoom after laying out: in book (single page) mode, laying out the document view or
    // going to a rectangle refits the page.
    pdfView.scaleFactor = fittedScale * zoom
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    // Scroll the point to the middle of the view.
    let scrollView = try XCTUnwrap(view.pdfScrollView)
    let native = visiblePoint.applying(AnnotationCoordinates(page: page).visibleToNative)
    let target = scrollView.convert(pdfView.convert(native, from: page), from: pdfView)
    scrollView.contentOffset = CGPoint(x: target.x - scrollView.bounds.width / 2,
                                       y: target.y - scrollView.bounds.height / 2)
    // PDFKit redraws tiles and annotation layers asynchronously after a zoom.
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.0))
    XCTAssertEqual(pdfView.scaleFactor, fittedScale * zoom, accuracy: 0.001, "harness zoom")
    return try InkSharpness.snapshot(view)
  }

  /// The module's ink overlay views currently installed on pages.
  var inkOverlays: [InkPageOverlayView] {
    func collect(_ view: UIView) -> [InkPageOverlayView] {
      ((view as? InkPageOverlayView).map { [$0] } ?? []) + view.subviews.flatMap(collect)
    }
    return collect(view.pdfView)
  }

  /// Snapshot with the module's ink overlays hidden, leaving whatever PDFKit draws itself.
  func snapshotHidingInkOverlays() throws -> CGImage {
    let overlays = inkOverlays
    overlays.forEach { $0.isHidden = true }
    defer { overlays.forEach { $0.isHidden = false } }
    return try InkSharpness.snapshot(view)
  }

  /// Point in the module view's coordinates (where ink-mode touches land) of a visible page point.
  func displayPoint(of visiblePoint: CGPoint, page index: Int = 0) throws -> CGPoint {
    let page = try XCTUnwrap(document.page(at: index))
    let native = visiblePoint.applying(AnnotationCoordinates(page: page).visibleToNative)
    return view.convert(view.pdfView.convert(native, from: page), from: view.pdfView)
  }

  /// Image-pixel rectangle of a visible page rectangle in the last rendered snapshot.
  func pixelRect(of visibleRect: CGRect, page index: Int = 0,
                 scale: CGFloat = UIScreen.main.scale) throws -> CGRect {
    let page = try XCTUnwrap(document.page(at: index))
    let native = visibleRect.applying(AnnotationCoordinates(page: page).visibleToNative)
    let inView = view.convert(view.pdfView.convert(native, from: page), from: view.pdfView)
    return inView.applying(CGAffineTransform(scaleX: scale, y: scale))
  }
}

/// Finds the layers that draw the ink seen in a snapshot, and the resolution they draw it at.
enum InkLayers {
  /// A layer that draws ink seen in a snapshot, with the backing store resolution it has and
  /// the one it needs to be as sharp as the screen.
  struct Layer: CustomStringConvertible {
    let layer: String
    let contentsScale: CGFloat
    let screenScale: CGFloat

    var description: String {
      let has = String(format: "%.2f", contentsScale)
      return "\(layer) contentsScale \(has), on screen \(String(format: "%.2f", screenScale))"
    }
  }

  /// Layers whose backing store has fewer pixels per point than the screen shows them at, and
  /// that draw ink in `probe` (image pixels of `harness`'s snapshot): hiding such a layer takes
  /// at least a quarter of the ink out of the probe. On screen, Core Animation magnifies such a
  /// bitmap, so the ink looks blocky. The snapshot can't show that: `drawHierarchy` draws these
  /// layers' content again at the snapshot's scale.
  @MainActor static func lowResolution(in harness: InkRenderHarness, probe: CGRect) throws -> [Layer] {
    try drawing(in: harness, probe: probe).filter { $0.contentsScale < $0.screenScale * 0.95 }
  }

  /// Every layer with content that draws ink in `probe` (see `lowResolution`).
  @MainActor static func drawing(in harness: InkRenderHarness, probe: CGRect) throws -> [Layer] {
    let window = try XCTUnwrap(harness.view.window)
    let total = try redInk(in: InkSharpness.snapshot(harness.view), region: probe)
    XCTAssertGreaterThan(total, 10, "no ink in the probe")
    func layers(_ layer: CALayer) -> [CALayer] {
      [layer] + (layer.sublayers ?? []).flatMap(layers)
    }
    var drawing: [Layer] = []
    for layer in layers(harness.view.pdfView.layer) where layer.contents != nil && !layer.isHidden {
      layer.isHidden = true
      let remaining = try redInk(in: InkSharpness.snapshot(harness.view), region: probe)
      layer.isHidden = false
      guard remaining < total * 0.75 else { continue }
      let pointsOnScreen = layer.convert(CGRect(x: 0, y: 0, width: 100, height: 0), to: window.layer).width / 100
      drawing.append(Layer(layer: "\(type(of: layer))", contentsScale: layer.contentsScale,
                              screenScale: pointsOnScreen * window.screen.scale))
    }
    return drawing
  }

  /// Sum of red-ink coverage (red on white: the green channel's drop) over `region`.
  private static func redInk(in image: CGImage, region: CGRect) throws -> CGFloat {
    let pixels = try RGBAImage(image)
    let clipped = region.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    var sum: CGFloat = 0
    for y in Int(clipped.minY) ..< Int(clipped.maxY) {
      for x in Int(clipped.minX) ..< Int(clipped.maxX) {
        let rgb = pixels.rgb(x: x, y: y)
        if rgb.x > 180 { sum += CGFloat(max(0, rgb.x - rgb.y) / 255) }
      }
    }
    return sum
  }
}
