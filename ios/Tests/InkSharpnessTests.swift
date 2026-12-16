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

  private func attach(_ image: CGImage, _ name: String) {
    let attachment = XCTAttachment(image: UIImage(cgImage: image))
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
