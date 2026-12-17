@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

/// Everything that acts on ink keeps the geometry it had before ink moved to page overlays:
/// eraser hit-testing, move, selection outlines, thumbnails and page rendering. And the ink on
/// screen follows every change to the page's ink.
final class InkGeometryTests: XCTestCase {
  /// A horizontal 2pt stroke on a blank, unrotated, uncropped A4 page, where visible
  /// (interchange) coordinates equal page coordinates.
  private static let strokeY: CGFloat = 400
  private static let lineWidth: CGFloat = 2

  private static func inkJSON(y: CGFloat = strokeY) -> String {
    var model = AnnotationModel(id: "ink", type: "ink", page: 0, color: "#FF0000", createdAt: 123)
    model.lineWidth = lineWidth
    model.paths = [stride(from: 250, through: 450, by: 10).map { ["x": CGFloat($0), "y": y] }]
    return AnnotationSerializer.serialize(AnnotationsData(annotations: [model]))!
  }

  /// Scanned window across a stroke at `y`, wide enough for its cross-section plus background.
  private static func probe(y: CGFloat) -> CGRect {
    CGRect(x: 330, y: y - 6, width: 40, height: 12)
  }

  // MARK: - Eraser

  @MainActor func testErasingOnAnInkStrokeRemovesItFromThePageAndTheScreen() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    harness.view.setAnnotationMode("eraser")

    // 4pt off the centre line is beside the 2pt stroke but inside the 5pt eraser reach.
    try tapEraser(on: harness, at: CGPoint(x: 350, y: Self.strokeY + 4))

    XCTAssertEqual(try page(of: harness).annotations.count, 0)
    XCTAssertLessThan(try screenInk(harness, y: Self.strokeY), 0.1, "erased ink must leave the screen")
  }

  @MainActor func testErasingJustBesideAnInkStrokeKeepsIt() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    harness.view.setAnnotationMode("eraser")

    try tapEraser(on: harness, at: CGPoint(x: 350, y: Self.strokeY + 7))

    XCTAssertEqual(try page(of: harness).annotations.count, 1)
    XCTAssertGreaterThan(try screenInk(harness, y: Self.strokeY), 0.9)
  }

  // MARK: - Move

  @MainActor func testInkFollowsTheStrokeWhileItIsDragged() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    harness.view.setAnnotationMode("move")
    let pan = GeometryTestPan()

    try drag(pan, on: harness, from: CGPoint(x: 350, y: Self.strokeY), to: CGPoint(x: 350, y: 300), end: false)

    XCTAssertTrue(try page(of: harness).annotations.first is InkPDFAnnotation)
    XCTAssertGreaterThan(try screenInk(harness, y: 300), 0.9, "the dragged preview must show on screen")
    XCTAssertLessThan(try screenInk(harness, y: Self.strokeY), 0.1, "the stroke must leave its old place")
    pan.suppliedState = .cancelled
    harness.view.handleMovePan(pan)
  }

  @MainActor func testMovedInkStaysSharpInkAndItsOutlineMatchesTheStroke() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    harness.view.setAnnotationMode("move")

    try drag(GeometryTestPan(), on: harness, from: CGPoint(x: 350, y: Self.strokeY), to: CGPoint(x: 350, y: 300))

    let page = try page(of: harness)
    XCTAssertEqual(page.annotations.count, 1)
    XCTAssertTrue(page.annotations.first is InkPDFAnnotation, "moved ink must be rebuilt as the same kind")
    let moved = try XCTUnwrap(AnnotationSerializer.deserialize(from: harness.view.serializeCurrentAnnotations())?
      .annotations.first?.decodedPaths.first)
    XCTAssertEqual(moved.first?.x ?? 0, 250, accuracy: 0.001)
    XCTAssertEqual(moved.first?.y ?? 0, 300, accuracy: 0.001)

    // The stroke from x 250 to 450 at y 300, padded by the 10pt minimum outline padding.
    let documentView = try XCTUnwrap(harness.view.pdfView.documentView)
    let expected = documentView.convert(
      harness.view.pdfView.convert(CGRect(x: 240, y: 290, width: 220, height: 20), from: page),
      from: harness.view.pdfView
    )
    let outline = try XCTUnwrap(harness.view.editingOverlayLayer?.path).boundingBoxOfPath
    XCTAssertEqual(outline.minX, expected.minX, accuracy: 0.01)
    XCTAssertEqual(outline.minY, expected.minY, accuracy: 0.01)
    XCTAssertEqual(outline.width, expected.width, accuracy: 0.01)
    XCTAssertEqual(outline.height, expected.height, accuracy: 0.01)

    XCTAssertGreaterThan(try screenInk(harness, y: 300), 0.9)
    XCTAssertLessThan(try screenInk(harness, y: Self.strokeY), 0.1)
    let zoomed = try harness.render(zoom: 4, centeredOn: CGPoint(x: 350, y: 300))
    let probe = try harness.pixelRect(of: Self.probe(y: 300))
    let profile = try InkSharpness.measure(zoomed, region: probe, stroke: .horizontal)
    XCTAssertGreaterThan(profile.samples, 10)
    XCTAssertLessThan(profile.edgeWidth, 2, "\(profile)")
    XCTAssertEqual(try LayerBudget.oversizedInkLayers(in: harness, probe: probe, stroke: .horizontal)
      .map(\.description), [])
  }

  // MARK: - Thumbnails and page rendering

  @MainActor func testPageThumbnailAndPageRenderingIncludeTheInkInTheSamePlace() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    _ = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let page = try page(of: harness)
    let box = page.bounds(for: .cropBox)

    let thumbnail = try XCTUnwrap(page.thumbnail(of: box.size, for: .cropBox).cgImage)
    try assertStroke(in: thumbnail, pageSize: box.size, "thumbnail")

    try assertStroke(in: render(page), pageSize: box.size, "page render")
  }

  @MainActor func testPagesDrawnIntoAPDFIncludeTheInkInTheSamePlace() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    _ = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let page = try page(of: harness)
    let box = page.bounds(for: .cropBox)

    let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: box.size)).pdfData { context in
      context.beginPage()
      // UIKit's PDF context is y-down; PDFKit draws pages y-up.
      context.cgContext.translateBy(x: 0, y: box.height)
      context.cgContext.scaleBy(x: 1, y: -1)
      page.draw(with: .cropBox, to: context.cgContext)
    }
    let printed = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
    try assertStroke(in: render(printed), pageSize: box.size, "page drawn into a PDF")
  }

  @MainActor func testSavedDocumentKeepsTheInkInTheSamePlace() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    _ = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let box = try page(of: harness).bounds(for: .cropBox)

    let data = try XCTUnwrap(harness.document.dataRepresentation())
    let reopened = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
    XCTAssertEqual(reopened.annotations.count, 1)
    try assertStroke(in: render(reopened), pageSize: box.size, "saved and reopened document")
  }

  // MARK: - Tiles

  func testAStrokeCountsForEveryTileItsWidthCanReach() {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 250, y: Self.strokeY))
    path.addLine(to: CGPoint(x: 450, y: Self.strokeY))
    let stroke = InkStroke(path: path, color: UIColor.red.cgColor, lineWidth: Self.lineWidth)

    // The 2pt stroke paints 1pt either side of its path, and round caps 1pt past its ends.
    XCTAssertTrue(stroke.mayPaint(in: CGRect(x: 300, y: Self.strokeY + 0.9, width: 50, height: 50)), "above")
    XCTAssertTrue(stroke.mayPaint(in: CGRect(x: 300, y: Self.strokeY - 50.9, width: 50, height: 50)), "below")
    XCTAssertTrue(stroke.mayPaint(in: CGRect(x: 450.9, y: Self.strokeY - 25, width: 50, height: 50)), "past the end")
    XCTAssertFalse(stroke.mayPaint(in: CGRect(x: 300, y: Self.strokeY + 5, width: 50, height: 50)), "well above")
    XCTAssertFalse(stroke.mayPaint(in: CGRect(x: 460, y: Self.strokeY - 25, width: 50, height: 50)), "well past")
  }

  // MARK: - Annotation set reloads

  @MainActor func testReplacingTheAnnotationSetRedrawsTheInkOnScreen() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    XCTAssertGreaterThan(try screenInk(harness, y: Self.strokeY), 0.9)

    harness.view.loadAnnotations(from: Self.inkJSON(y: 300))

    XCTAssertGreaterThan(try screenInk(harness, y: 300), 0.9)
    XCTAssertLessThan(try screenInk(harness, y: Self.strokeY), 0.1)
  }

  @MainActor func testClearingTheAnnotationSetRemovesTheInkFromTheScreen() throws {
    let harness = try loadedHarness()
    defer { harness.tearDown() }
    XCTAssertGreaterThan(try screenInk(harness, y: Self.strokeY), 0.9)

    harness.view.loadAnnotations(from: nil)

    XCTAssertLessThan(try screenInk(harness, y: Self.strokeY), 0.1)
  }

  // MARK: - Helpers

  @MainActor private func loadedHarness() throws -> InkRenderHarness {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    harness.view.loadAnnotations(from: Self.inkJSON())
    return harness
  }

  @MainActor private func page(of harness: InkRenderHarness) throws -> PDFPage {
    try XCTUnwrap(harness.document.page(at: 0))
  }

  /// Peak ink coverage on screen, at the fitted scale, across a stroke position at `y`.
  @MainActor private func screenInk(_ harness: InkRenderHarness, y: CGFloat) throws -> CGFloat {
    let image = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    return try InkSharpness.measure(image, region: harness.pixelRect(of: Self.probe(y: y)), stroke: .horizontal)
      .peakCoverage
  }

  @MainActor private func tapEraser(on harness: InkRenderHarness, at visiblePoint: CGPoint) throws {
    _ = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let tap = GeometryTestTap()
    tap.suppliedLocation = try harness.view.pdfView.convert(visiblePoint, from: page(of: harness))
    harness.view.handleEraserTap(tap)
  }

  @MainActor private func drag(_ pan: GeometryTestPan, on harness: InkRenderHarness, from start: CGPoint,
                               to end: CGPoint, end finish: Bool = true) throws {
    _ = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: Self.strokeY))
    let page = try page(of: harness)
    pan.suppliedLocation = harness.view.pdfView.convert(start, from: page)
    pan.suppliedState = .began
    harness.view.handleMovePan(pan)
    pan.suppliedLocation = harness.view.pdfView.convert(end, from: page)
    pan.suppliedState = .changed
    harness.view.handleMovePan(pan)
    guard finish else { return }
    pan.suppliedState = .ended
    harness.view.handleMovePan(pan)
  }

  /// `page`'s crop box drawn by PDFKit on white into a top-left bitmap at 2 px per point.
  private func render(_ page: PDFPage) throws -> CGImage {
    let box = page.bounds(for: .cropBox)
    let scale: CGFloat = 2
    let context = try XCTUnwrap(CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale),
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(UIColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    context.scaleBy(x: scale, y: scale)
    page.draw(with: .cropBox, to: context)
    return try XCTUnwrap(context.makeImage())
  }

  /// The 2pt stroke at x 250...450, y 400 (page points, y-up) in a top-left image of the page.
  private func assertStroke(in image: CGImage, pageSize: CGSize, _ name: String,
                            file: StaticString = #filePath, line: UInt = #line) throws {
    let scale = CGFloat(image.width) / pageSize.width
    let flip = CGAffineTransform(translationX: 0, y: pageSize.height).scaledBy(x: 1, y: -1)
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
    let probe = Self.probe(y: Self.strokeY).applying(flip)
    let profile = try InkSharpness.measure(image, region: probe, stroke: .horizontal)
    XCTAssertGreaterThan(profile.samples, 10, "\(name): \(profile)", file: file, line: line)
    let centre = CGPoint(x: 350, y: Self.strokeY).applying(flip).y
    XCTAssertEqual(profile.center, centre, accuracy: 1, "\(name): \(profile)", file: file, line: line)
    XCTAssertEqual(profile.strokeWidth, Self.lineWidth * scale, accuracy: 0.6 * scale, "\(name): \(profile)",
                   file: file, line: line)
    let beside = Self.probe(y: Self.strokeY + 20).applying(flip)
    XCTAssertLessThan(try InkSharpness.measure(image, region: beside, stroke: .horizontal).peakCoverage, 0.1,
                      "\(name): ink beside the stroke", file: file, line: line)
  }
}

private final class GeometryTestPan: UIPanGestureRecognizer {
  var suppliedLocation: CGPoint = .zero
  var suppliedState: UIGestureRecognizer.State = .possible
  override var state: UIGestureRecognizer.State {
    get { suppliedState }
    set { suppliedState = newValue }
  }

  override func location(in _: UIView?) -> CGPoint {
    suppliedLocation
  }
}

private final class GeometryTestTap: UITapGestureRecognizer {
  var suppliedLocation: CGPoint = .zero
  override func location(in _: UIView?) -> CGPoint {
    suppliedLocation
  }
}
