@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

final class InkSharpnessTests: XCTestCase {
  /// A horizontal 2pt stroke through blank page area, in interchange (visible) coordinates.
  private static let strokeY: CGFloat = 400
  private static let lineWidth: CGFloat = 2
  private static let inkJSON: String = {
    var model = AnnotationModel(id: "ink", type: "ink", page: 0, color: "#FF0000", createdAt: 123)
    model.lineWidth = lineWidth
    model.paths = [stride(from: 250, through: 450, by: 10).map { ["x": CGFloat($0), "y": strokeY] }]
    return AnnotationSerializer.serialize(AnnotationsData(annotations: [model]))!
  }()

  /// Scanned window across the stroke: wide enough for its full cross-section plus background.
  private static let probe = CGRect(x: 330, y: strokeY - 6, width: 40, height: 12)

  @MainActor func testLoadedInkStaysSharpWhenZoomedInContinuousMode() throws {
    let harness = try InkRenderHarness(document: AnnotationTestFixture.document())
    defer { harness.tearDown() }
    harness.view.loadAnnotations(from: Self.inkJSON)

    let fitted = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let fittedProfile = try InkSharpness.measure(fitted, region: harness.pixelRect(of: Self.probe),
                                                 stroke: .horizontal)
    let zoomed = try harness.render(zoom: 4, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let zoomedProfile = try InkSharpness.measure(zoomed, region: harness.pixelRect(of: Self.probe),
                                                 stroke: .horizontal)
    attach(fitted, "fitted")
    attach(zoomed, "4x zoom")

    XCTAssertGreaterThan(fittedProfile.samples, 10)
    XCTAssertGreaterThan(zoomedProfile.samples, 10)
    // A crisp edge is about one device pixel wide at any zoom. Stretching the fitted
    // appearance by 4x widens it to several pixels.
    XCTAssertLessThan(zoomedProfile.edgeWidth, 2, "fitted \(fittedProfile), zoomed \(zoomedProfile)")
  }

  @MainActor func testLoadedInkOnA4PageDrawsFromBoundedLayersAndStaysSharpAt4xZoom() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    harness.view.loadAnnotations(from: Self.inkJSON)

    let zoomed = try harness.render(zoom: 4, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let probe = try harness.pixelRect(of: Self.probe)
    let profile = try InkSharpness.measure(zoomed, region: probe, stroke: .horizontal)
    attach(zoomed, "A4 4x zoom")

    XCTAssertEqual(try LayerBudget.oversizedInkLayers(in: harness, probe: probe, stroke: .horizontal)
      .map(\.description), [], "ink must not draw from a backing store over \(LayerBudget.maxBackingStoreSide) px")
    XCTAssertGreaterThan(profile.samples, 10)
    XCTAssertLessThan(profile.edgeWidth, 2, "\(profile)")
  }

  @MainActor func testLoadedInkIsDrawnAtScreenResolutionWhenZoomedIn() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    harness.view.loadAnnotations(from: Self.inkJSON)

    for zoom: CGFloat in [1, 4] {
      _ = try harness.render(zoom: zoom, centeredOn: CGPoint(x: 350, y: Self.strokeY))
      let probe = try harness.pixelRect(of: Self.probe)
      XCTAssertFalse(try LayerBudget.inkLayers(in: harness, probe: probe).isEmpty, "at \(zoom)x: no layer draws the ink")
      // A layer drawing ink at fewer pixels per point than the screen shows is magnified on
      // screen and looks blocky, however sharp the snapshot is.
      XCTAssertEqual(try LayerBudget.lowResolutionInkLayers(in: harness, probe: probe).map(\.description), [],
                     "at \(zoom)x: ink must be drawn at the screen's resolution")
    }
  }

  @MainActor func testLoadedInkKeepsItsPlaceAndWidthAtTheFittedScale() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    harness.view.loadAnnotations(from: Self.inkJSON)

    let fitted = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let probe = try harness.pixelRect(of: Self.probe)
    let profile = try InkSharpness.measure(fitted, region: probe, stroke: .horizontal)
    let scale = UIScreen.main.scale
    XCTAssertGreaterThan(profile.samples, 10)
    // Expected from the model: 2pt at the fitted scale, centred on the stroke's page y.
    XCTAssertEqual(profile.strokeWidth, Self.lineWidth * harness.fittedScale * scale, accuracy: 0.6, "\(profile)")
    let line = try harness.pixelRect(of: CGRect(x: 330, y: Self.strokeY, width: 40, height: 0))
    XCTAssertEqual(profile.center, line.midY, accuracy: 1, "\(profile)")
  }

  @MainActor func testLoadedInkIsDrawnOnlyOnce() throws {
    // Half-transparent ink shows a second drawing in the same place: coverage 0.75, not 0.5.
    var model = AnnotationModel(id: "ink", type: "ink", page: 0, color: "#FF000080", createdAt: 123)
    model.lineWidth = 8
    model.paths = [[["x": 250, "y": Self.strokeY], ["x": 450, "y": Self.strokeY]]]
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    harness.view.loadAnnotations(from: AnnotationSerializer.serialize(AnnotationsData(annotations: [model])))

    let image = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let profile = try InkSharpness.measure(image, region: harness.pixelRect(of: Self.probe), stroke: .horizontal)
    XCTAssertEqual(harness.inkOverlays.count, 1)
    XCTAssertEqual(profile.peakCoverage, 0.5, accuracy: 0.1, "ink must be drawn once: \(profile)")
  }

  @MainActor func testLoadedInkOnAPageScrolledToLaterIsDrawnOnlyOnce() throws {
    // PDFKit may draw a page before it asks for the page's overlay.
    let document = try InkRenderHarness.blankDocument()
    for index in 1 ..< 4 {
      try document.insert(XCTUnwrap(InkRenderHarness.blankDocument().page(at: 0)), at: index)
    }
    var model = AnnotationModel(id: "ink", type: "ink", page: 3, color: "#FF000080", createdAt: 123)
    model.lineWidth = 8
    model.paths = [[["x": 250, "y": Self.strokeY], ["x": 450, "y": Self.strokeY]]]
    let harness = try InkRenderHarness(document: document)
    defer { harness.tearDown() }
    harness.view.loadAnnotations(from: AnnotationSerializer.serialize(AnnotationsData(annotations: [model])))

    let image = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY), page: 3)
    let profile = try InkSharpness.measure(image, region: harness.pixelRect(of: Self.probe, page: 3),
                                           stroke: .horizontal)
    XCTAssertEqual(profile.peakCoverage, 0.5, accuracy: 0.1, "ink must be drawn once: \(profile)")
  }

  @MainActor func testInkStillShowsInAPDFViewWithoutTheInkOverlay() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    // A plain PDFView above the module's view: it has no ink overlay, so only PDFKit can draw its ink.
    let document = try InkRenderHarness.blankDocument()
    let page = try XCTUnwrap(document.page(at: 0))
    var model = AnnotationModel(id: "ink", type: "ink", page: 0, color: "#FF0000", createdAt: 123)
    model.lineWidth = Self.lineWidth
    model.paths = [[["x": 250, "y": Self.strokeY], ["x": 450, "y": Self.strokeY]]]
    let annotation = try XCTUnwrap(AnnotationSerializer.toPDFAnnotation(model, pageBounds: page.bounds(for: .cropBox)))
    XCTAssertTrue(annotation is InkPDFAnnotation)
    page.addAnnotation(annotation)
    let plain = PDFView(frame: harness.view.bounds)
    plain.autoScales = true
    plain.document = document
    harness.view.addSubview(plain)
    plain.layoutIfNeeded()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.0))

    let image = try InkSharpness.snapshot(plain)
    let scale = UIScreen.main.scale
    let probe = plain.convert(Self.probe, from: page).applying(CGAffineTransform(scaleX: scale, y: scale))
    XCTAssertGreaterThan(try InkSharpness.measure(image, region: probe, stroke: .horizontal).peakCoverage, 0.9,
                         "ink must show where no ink overlay draws it")
  }

  @MainActor func testInkDrawnAtTheFittedScaleStaysSharpAt4xZoomAndKeepsItsPoints() throws {
    try assertLiveInkStaysSharpAt4xZoom(drawnAtZoom: 1)
  }

  @MainActor func testInkDrawnWhileZoomedInStaysSharpAt4xZoomAndKeepsItsPoints() throws {
    try assertLiveInkStaysSharpAt4xZoom(drawnAtZoom: 4)
  }

  /// Draws a horizontal stroke through the ink-mode touch path at `zoom`, then checks the
  /// emitted points and the stroke's sharpness at 4x zoom.
  @MainActor private func assertLiveInkStaysSharpAt4xZoom(drawnAtZoom zoom: CGFloat,
                                                          file: StaticString = #filePath, line: UInt = #line) throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let center = CGPoint(x: 350, y: Self.strokeY)
    // Stays on screen at 4x zoom, so every touch lands on the visible page.
    let drawn = stride(from: 300, through: 400, by: 10).map { CGPoint(x: CGFloat($0), y: Self.strokeY) }

    _ = try harness.render(zoom: zoom, centeredOn: center)
    harness.view.annotationLineWidth = Self.lineWidth
    harness.view.setAnnotationMode("ink")
    let overlay = try XCTUnwrap(harness.view.inkOverlayView, file: file, line: line)
    let touches = try drawn.map { try harness.displayPoint(of: $0) }
    overlay.onBegan?(touches[0])
    touches.dropFirst().forEach { overlay.onMoved?($0) }
    overlay.onEnded?()

    let saved = try XCTUnwrap(AnnotationSerializer.deserialize(from: harness.view.serializeCurrentAnnotations())?
      .annotations, file: file, line: line)
    XCTAssertEqual(saved.count, 1, file: file, line: line)
    let points = try XCTUnwrap(saved.first?.decodedPaths.first, file: file, line: line)
    XCTAssertEqual(points.count, drawn.count, file: file, line: line)
    for (point, expected) in zip(points, drawn) {
      XCTAssertEqual(point.x, expected.x, accuracy: 0.01, file: file, line: line)
      XCTAssertEqual(point.y, expected.y, accuracy: 0.01, file: file, line: line)
    }

    // Ink mode disables scrolling and zooming, so the user leaves it before zooming in.
    harness.view.setAnnotationMode("none")
    let zoomed = try harness.render(zoom: 4, centeredOn: center)
    let probe = try harness.pixelRect(of: Self.probe)
    let profile = try InkSharpness.measure(zoomed, region: probe, stroke: .horizontal)
    attach(zoomed, "drawn at \(zoom)x, shown at 4x")
    XCTAssertEqual(try LayerBudget.oversizedInkLayers(in: harness, probe: probe, stroke: .horizontal)
      .map(\.description), [], "ink must not draw from a backing store over \(LayerBudget.maxBackingStoreSide) px",
      file: file, line: line)
    XCTAssertGreaterThan(profile.samples, 10, file: file, line: line)
    XCTAssertLessThan(profile.edgeWidth, 2, "\(profile)", file: file, line: line)
    // Only the module's bounded overlay tiles draw the stroke: the oversized-layer check
    // above depends on how large PDFKit makes its annotation layer, which varies by iOS version.
    let withoutOverlays = try harness.snapshotHidingInkOverlays()
    XCTAssertLessThan(try InkSharpness.measure(withoutOverlays, region: probe, stroke: .horizontal).peakCoverage, 0.1,
                      "ink must not be drawn through PDFKit's own annotation layer", file: file, line: line)
  }

  // MARK: - Book mode, rotated and cropped pages

  /// An "L" in visible (interchange) coordinates: a horizontal stroke ending left of a
  /// vertical one, so position and orientation on screen are both checked.
  private static let horizontalY: CGFloat = 300
  private static let verticalX: CGFloat = 380
  private static let lShapeJSON: String = {
    var horizontal = AnnotationModel(id: "h", type: "ink", page: 0, color: "#FF0000", createdAt: 123)
    horizontal.lineWidth = lineWidth
    horizontal.paths = [[["x": 200, "y": horizontalY], ["x": 350, "y": horizontalY]]]
    var vertical = AnnotationModel(id: "v", type: "ink", page: 0, color: "#FF0000", createdAt: 123)
    vertical.lineWidth = lineWidth
    vertical.paths = [[["x": verticalX, "y": 200], ["x": verticalX, "y": 400]]]
    return AnnotationSerializer.serialize(AnnotationsData(annotations: [horizontal, vertical]))!
  }()

  private static let lShapeCenter = CGPoint(x: 340, y: 320)
  private static let horizontalProbe = CGRect(x: 300, y: horizontalY - 6, width: 30, height: 12)
  private static let verticalProbe = CGRect(x: verticalX - 6, y: 320, width: 12, height: 40)

  /// Media box at the zero origin, crop box offset on both axes (as in `AnnotationTestFixture`).
  private static let media = CGSize(width: 800, height: 1000)
  private static let crop = CGRect(x: 100, y: 80, width: 600, height: 840)

  @MainActor func testLoadedInkOnRotatedCroppedPagesKeepsPlaceAndOrientationAndStaysSharpInContinuousMode() throws {
    for rotation in [0, 90, 180, 270] {
      try assertLShapeRendersSharplyInPlace(rotation: rotation, displayMode: "continuous")
    }
  }

  @MainActor func testLoadedInkInBookModeKeepsPlaceAndStaysSharpWhenZoomed() throws {
    try assertLShapeRendersSharplyInPlace(rotation: 0, crop: CGRect(origin: .zero, size: Self.media),
                                          displayMode: "book")
  }

  @MainActor func testLoadedInkOnTheNextPageStaysSharpWhenZoomedAfterABookModeTurn() throws {
    let document = try InkRenderHarness.blankDocument()
    let second = try XCTUnwrap(InkRenderHarness.blankDocument().page(at: 0))
    document.insert(second, at: 1)
    var model = AnnotationModel(id: "ink", type: "ink", page: 1, color: "#FF0000", createdAt: 123)
    model.lineWidth = Self.lineWidth
    model.paths = [[["x": 250, "y": Self.strokeY], ["x": 450, "y": Self.strokeY]]]
    let harness = try InkRenderHarness(document: document)
    defer { harness.tearDown() }
    harness.view.setDisplayMode("book")
    harness.view.loadAnnotations(from: AnnotationSerializer.serialize(AnnotationsData(annotations: [model])))
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
    XCTAssertTrue(harness.view.turnBookPage(.next, from: .key))
    RunLoop.current.run(until: Date(timeIntervalSinceNow: BookMode.turnDuration + 0.3))

    let zoomed = try harness.render(zoom: 4, centeredOn: CGPoint(x: 350, y: Self.strokeY), page: 1)
    attach(zoomed, "book mode, second page, 4x zoom")
    let probe = try harness.pixelRect(of: Self.probe, page: 1)
    let profile = try InkSharpness.measure(zoomed, region: probe, stroke: .horizontal)
    XCTAssertGreaterThan(profile.samples, 10, "\(profile)")
    XCTAssertEqual(profile.strokeWidth, Self.lineWidth * harness.fittedScale * 4 * UIScreen.main.scale,
                   accuracy: 1, "\(profile)")
    XCTAssertLessThan(profile.edgeWidth, 2, "\(profile)")
    XCTAssertEqual(try LayerBudget.oversizedInkLayers(in: harness, probe: probe, stroke: .horizontal)
      .map(\.description), [])
  }

  @MainActor func testLoadedInkOnRotatedCroppedPagesKeepsPlaceAndOrientationAndStaysSharpInBookMode() throws {
    for rotation in [0, 90, 180, 270] {
      try assertLShapeRendersSharplyInPlace(rotation: rotation, displayMode: "book")
    }
  }

  /// Loads the "L" on a blank page, then at the fitted scale and at 4x zoom checks that each
  /// stroke is where the model puts it, in its orientation, at its width, drawn from bounded
  /// layers and with crisp edges.
  @MainActor private func assertLShapeRendersSharplyInPlace(
    rotation: Int,
    crop: CGRect = crop,
    displayMode: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) throws {
    let document = try InkRenderHarness.blankDocument(media: Self.media, crop: crop, rotation: rotation)
    let harness = try InkRenderHarness(document: document)
    defer { harness.tearDown() }
    harness.view.setDisplayMode(displayMode)
    harness.view.loadAnnotations(from: Self.lShapeJSON)
    let screenScale = UIScreen.main.scale
    let context = "\(displayMode), rotation \(rotation), crop \(crop)"

    for zoom: CGFloat in [1, 4] {
      let image = try harness.render(zoom: zoom, centeredOn: Self.lShapeCenter)
      attach(image, "\(context), zoom \(zoom)")
      let expectedWidth = Self.lineWidth * harness.fittedScale * zoom * screenScale
      let horizontalProbe = try harness.pixelRect(of: Self.horizontalProbe)
      let verticalProbe = try harness.pixelRect(of: Self.verticalProbe)
      let horizontal = try InkSharpness.measure(image, region: horizontalProbe, stroke: .horizontal)
      let vertical = try InkSharpness.measure(image, region: verticalProbe, stroke: .vertical)
      let label = "\(context), zoom \(zoom): horizontal \(horizontal), vertical \(vertical)"

      XCTAssertGreaterThan(horizontal.samples, 10, label, file: file, line: line)
      XCTAssertGreaterThan(vertical.samples, 10, label, file: file, line: line)
      // Expected from the model: the horizontal stroke's visible y and the vertical stroke's visible x.
      let horizontalLine = try harness.pixelRect(of: CGRect(x: 300, y: Self.horizontalY, width: 30, height: 0))
      let verticalLine = try harness.pixelRect(of: CGRect(x: Self.verticalX, y: 320, width: 0, height: 40))
      XCTAssertEqual(horizontal.center, horizontalLine.midY, accuracy: 1.5, label, file: file, line: line)
      XCTAssertEqual(vertical.center, verticalLine.midX, accuracy: 1.5, label, file: file, line: line)
      XCTAssertEqual(horizontal.strokeWidth, expectedWidth, accuracy: 1, label, file: file, line: line)
      XCTAssertEqual(vertical.strokeWidth, expectedWidth, accuracy: 1, label, file: file, line: line)
      XCTAssertLessThan(horizontal.edgeWidth, 2, label, file: file, line: line)
      XCTAssertLessThan(vertical.edgeWidth, 2, label, file: file, line: line)
      if zoom > 1 {
        XCTAssertEqual(try LayerBudget.oversizedInkLayers(in: harness, probe: horizontalProbe, stroke: .horizontal)
          .map(\.description), [], "\(context): ink must not draw from an oversized backing store",
          file: file, line: line)
      }
    }
  }

  private func attach(_ image: CGImage, _ name: String) {
    let attachment = XCTAttachment(image: UIImage(cgImage: image))
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
