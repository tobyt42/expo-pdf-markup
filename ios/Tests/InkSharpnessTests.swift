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
    // above depends on how large PDFKit makes its annotation layer, which varies by simulator.
    let withoutOverlays = try harness.snapshotHidingInkOverlays()
    XCTAssertLessThan(try InkSharpness.measure(withoutOverlays, region: probe, stroke: .horizontal).peakCoverage, 0.1,
                      "ink must not be drawn through PDFKit's own annotation layer", file: file, line: line)
  }

  private func attach(_ image: CGImage, _ name: String) {
    let attachment = XCTAttachment(image: UIImage(cgImage: image))
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
