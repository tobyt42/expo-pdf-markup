@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

final class MarkerTests: XCTestCase {
  @MainActor func testPressInBookEdgeAndTapBesideMarkerTurnsPage() throws {
    let (view, window) = try showPage(mode: "book")
    defer { window.isHidden = true }
    let page = try XCTUnwrap(view.pdfView.currentPage)
    let center = screenPoint(CGPoint(x: 740, y: 500), page: page, in: view)
    var presses: [String] = []
    view.onMarkerPress.onEventSent = { if let id = $0["id"] as? String { presses.append(id) } }
    try view.loadMarkers(from: json([marker("next", x: 740, y: 500)]))

    XCTAssertNotNil(view.bookEdgeTurn(at: center))
    XCTAssertTrue(view.beginMarkerTouch(at: center))
    XCTAssertTrue(view.finishMarkerTouch(at: center, commit: true))
    XCTAssertEqual(presses, ["next"])
    XCTAssertEqual(view.pdfView.currentPage, page)
    let beside = CGPoint(x: center.x, y: center.y + 55)
    XCTAssertFalse(view.beginMarkerTouch(at: beside))
    view.handleBookTap(at: beside)
    XCTAssertEqual(try view.pdfView.document?.index(for: XCTUnwrap(view.pdfView.currentPage)), 1)
  }

  @MainActor func testStationaryLongPressDoesNotActivateMarker() throws {
    let (view, window) = try showPage()
    defer { window.isHidden = true }
    let page = try XCTUnwrap(view.pdfView.currentPage)
    let center = screenPoint(CGPoint(x: 400, y: 500), page: page, in: view)
    var presses = 0
    view.onMarkerPress.onEventSent = { _ in presses += 1 }
    try view.loadMarkers(from: json([marker("press", x: 400, y: 500)]))
    XCTAssertTrue(view.beginMarkerTouch(at: center))
    XCTAssertFalse(view.finishMarkerTouch(at: center, commit: true, duration: 0.6))
    XCTAssertEqual(presses, 0)
    XCTAssertTrue(view.beginMarkerTouch(at: center))
    XCTAssertTrue(view.finishMarkerTouch(at: center, commit: true, duration: 0.1))
    XCTAssertEqual(presses, 1)
  }

  @MainActor func testSmallestZoomAndOverlappingMarkersUseNearestCenter() throws {
    let (view, window) = try showPage()
    defer { window.isHidden = true }
    let page = try XCTUnwrap(view.pdfView.currentPage)
    let center = screenPoint(CGPoint(x: 400, y: 500), page: page, in: view)
    let other = screenPoint(CGPoint(x: 420, y: 500), page: page, in: view)
    var presses: [String] = []
    view.onMarkerPress.onEventSent = { if let id = $0["id"] as? String { presses.append(id) } }
    try view.loadMarkers(from: json([marker("first", x: 400, y: 500, size: 6),
                                     marker("second", x: 420, y: 500, size: 6)]))
    let nearEdge = CGPoint(x: center.x, y: center.y + 21)
    XCTAssertTrue(view.beginMarkerTouch(at: nearEdge))
    XCTAssertTrue(view.finishMarkerTouch(at: nearEdge, commit: true))
    XCTAssertTrue(view.beginMarkerTouch(at: other))
    XCTAssertTrue(view.finishMarkerTouch(at: other, commit: true))
    XCTAssertEqual(presses, ["first", "second"])
    XCTAssertFalse(view.beginMarkerTouch(at: CGPoint(x: center.x, y: center.y + 23)))

    XCTAssertTrue(view.beginMarkerTouch(at: center))
    XCTAssertEqual(view.moveMarkerTouch(at: CGPoint(x: center.x + 30, y: center.y)), .released)
    XCTAssertEqual(presses, ["first", "second"], "A drag on a press-only marker is released to the underlying viewer")
  }

  @MainActor func testMarkerLabelIsPressableBeyondTheCircleHitArea() throws {
    let (view, window) = try showPage()
    defer { window.isHidden = true }
    let page = try XCTUnwrap(view.pdfView.currentPage)
    var markerWithLabel = marker("label", x: 200, y: 500, size: 60)
    markerWithLabel["label"] = "Go to target marker"
    try view.loadMarkers(from: json([markerWithLabel]))
    let center = screenPoint(CGPoint(x: 200, y: 500), page: page, in: view)
    let labelTouch = CGPoint(x: center.x + 45, y: center.y)
    var presses: [String] = []
    view.onMarkerPress.onEventSent = { if let id = $0["id"] as? String { presses.append(id) } }
    XCTAssertTrue(view.beginMarkerTouch(at: labelTouch))
    XCTAssertTrue(view.finishMarkerTouch(at: labelTouch, commit: true))
    XCTAssertEqual(presses, ["label"])
  }

  @MainActor func testMovableMarkerClampsWithinPageAndCancelledDragRestoresPosition() throws {
    let (view, window) = try showPage()
    defer { window.isHidden = true }
    let page = try XCTUnwrap(view.pdfView.currentPage)
    let start = screenPoint(CGPoint(x: 400, y: 500), page: page, in: view)
    let outside = screenPoint(CGPoint(x: 900, y: 1100), page: page, in: view)
    var moves: [[String: Any]] = []
    view.onMarkerMoved.onEventSent = { moves.append($0) }
    try view.loadMarkers(from: json([marker("move", x: 400, y: 500, movable: true)]))
    view.setAnnotationMode("eraser")
    XCTAssertTrue(view.beginMarkerTouch(at: start))
    XCTAssertEqual(view.moveMarkerTouch(at: outside), .moving)
    XCTAssertTrue(view.finishMarkerTouch(at: outside, commit: false))
    XCTAssertTrue(moves.isEmpty)
    XCTAssertTrue(view.beginMarkerTouch(at: start), "Cancellation restores the starting point")
    XCTAssertEqual(view.moveMarkerTouch(at: outside), .moving)
    XCTAssertTrue(moves.isEmpty)
    XCTAssertTrue(view.finishMarkerTouch(at: outside, commit: true))
    XCTAssertEqual(moves.count, 1)
    XCTAssertEqual(moves.first?["id"] as? String, "move")
    XCTAssertEqual(moves.first?["page"] as? Int, 0)
    let point = try XCTUnwrap(moves.first?["point"] as? [String: CGFloat])
    XCTAssertEqual(try XCTUnwrap(point["x"]), 800, accuracy: 0.01)
    XCTAssertEqual(try XCTUnwrap(point["y"]), 1000, accuracy: 0.01)
    XCTAssertFalse(view.beginMarkerTouch(at: start), "The drop persists until the host changes markers")
  }

  @MainActor func testBadInputAndLiveUpdates() throws {
    let (view, window) = try showPage()
    defer { window.isHidden = true }
    let page = try XCTUnwrap(view.pdfView.currentPage)
    let start = screenPoint(CGPoint(x: 400, y: 500), page: page, in: view)
    let next = screenPoint(CGPoint(x: 600, y: 500), page: page, in: view)
    let original = view.getPosition()
    var presses: [String] = []
    view.onMarkerPress.onEventSent = { if let id = $0["id"] as? String { presses.append(id) } }
    try view.loadMarkers(from: json([marker("duplicate", x: 400, y: 500), ["id": "missing"],
                                     marker("absent", page: 9, x: 400, y: 500),
                                     marker("duplicate", x: 600, y: 500)]))
    XCTAssertFalse(view.beginMarkerTouch(at: start))
    XCTAssertTrue(view.beginMarkerTouch(at: next))
    XCTAssertTrue(view.finishMarkerTouch(at: next, commit: true))
    XCTAssertEqual(presses, ["duplicate"])
    for input in ["no JSON", "", nil] as [String?] {
      view.loadMarkers(from: input)
      XCTAssertFalse(view.beginMarkerTouch(at: next))
    }
    XCTAssertEqual(view.getPosition(), original)
  }

  @MainActor func testPressableMarkerTakesPriorityAndInertMarkerDoesNotHideEditableAnnotation() throws {
    let (view, window) = try showPage()
    defer { window.isHidden = true }
    let page = try XCTUnwrap(view.pdfView.currentPage)
    let center = screenPoint(CGPoint(x: 400, y: 500), page: page, in: view)
    let annotation = AnnotationModel(id: "editable", type: "highlight", page: 0, color: "#FF0000",
                                     bounds: AnnotationBounds(x: 380, y: 480, width: 40, height: 40))
    view.loadAnnotations(from: AnnotationSerializer.serialize(AnnotationsData(annotations: [annotation])))
    var edits: [String] = []
    view.onAnnotationsChanged.onEventSent = { if let json = $0["annotations"] as? String { edits.append(json) } }
    var presses: [String] = []
    view.onMarkerPress.onEventSent = { if let id = $0["id"] as? String { presses.append(id) } }
    view.setAnnotationMode("eraser")
    try view.loadMarkers(from: json([marker("press", x: 400, y: 500)]))
    XCTAssertTrue(view.beginMarkerTouch(at: center))
    XCTAssertTrue(view.finishMarkerTouch(at: center, commit: true))
    XCTAssertEqual(presses, ["press"])
    XCTAssertTrue(edits.isEmpty)
    XCTAssertEqual(AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations())?.annotations.map(\.id),
                   ["editable"])

    try view.loadMarkers(from: json([marker("inert", x: 400, y: 500, pressable: false)]))
    XCTAssertFalse(view.beginMarkerTouch(at: center))
    let tap = MarkerTestTap()
    tap.point = view.pdfView.convert(center, from: view)
    view.handleEraserTap(tap)
    XCTAssertEqual(edits.count, 1)
    XCTAssertEqual(AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations())?.annotations.count, 0)
    XCTAssertFalse(view.beginMarkerTouch(at: center), "The inert marker remains separate from the eraser")

    view.loadAnnotations(from: AnnotationSerializer.serialize(AnnotationsData(annotations: [annotation])))
    view.setAnnotationMode("move")
    XCTAssertFalse(view.beginMarkerTouch(at: center))
    let pan = MarkerTestPan()
    pan.point = tap.point
    pan.suppliedState = .began
    view.handleMovePan(pan)
    let moved = screenPoint(CGPoint(x: 450, y: 520), page: page, in: view)
    pan.point = view.pdfView.convert(moved, from: view)
    pan.suppliedState = .changed
    view.handleMovePan(pan)
    pan.suppliedState = .ended
    view.handleMovePan(pan)
    XCTAssertEqual(edits.count, 2)
    let emitted = AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations())
    let movedModel = try XCTUnwrap(emitted?.annotations.first)
    XCTAssertEqual(movedModel.id, "editable")
    XCTAssertEqual(try XCTUnwrap(movedModel.bounds?.x), 430, accuracy: 0.1)
    XCTAssertFalse(view.beginMarkerTouch(at: center))
  }

  @MainActor func testMarkersDrawAboveBothAnnotationLayersInCroppedRotatedAndZoomedLayouts() throws {
    for (rotation, mode) in [(0, "continuous"), (90, "book"), (270, "continuous")] {
      let document = try InkRenderHarness.blankDocument(media: CGSize(width: 800, height: 1000),
                                                        crop: CGRect(x: 35, y: 60, width: 700, height: 850),
                                                        rotation: rotation)
      let harness = try InkRenderHarness(document: document)
      defer { harness.tearDown() }
      let view = harness.view
      view.setDisplayMode(mode)
      let ink = TestInk.json()
      view.loadAnnotations(from: ink)
      view.loadReadOnlyAnnotations(from: ink)
      var top = marker("top", x: 350, y: 400, size: 48)
      top["color"] = "rgb(32,64,128)"
      try view.loadMarkers(from: json([top]))
      let image = try harness.render(zoom: 2, centeredOn: CGPoint(x: 350, y: 400))
      let pixel = try harness.pixelRect(of: CGRect(x: 349, y: 399, width: 2, height: 2))
      let rgb = try RGBAImage(image).rgb(x: Int(pixel.midX), y: Int(pixel.midY))
      XCTAssertEqual(rgb.x, 32, accuracy: 3, "The blue marker covers both red ink layers")
      XCTAssertEqual(rgb.y, 64, accuracy: 3)
      XCTAssertEqual(rgb.z, 128, accuracy: 3)
      let attachment = XCTAttachment(image: UIImage(cgImage: image))
      attachment.name = "Markers over ink, rotation \(rotation), \(mode)"
      attachment.lifetime = .keepAlways
      add(attachment)
      let center = try harness.displayPoint(of: CGPoint(x: 350, y: 400))
      XCTAssertTrue(view.beginMarkerTouch(at: center))
      XCTAssertTrue(view.finishMarkerTouch(at: center, commit: true))
    }
  }

  @MainActor func testAccessibleMarkersReadInPageOrderAndActivateThroughAccessibility() throws {
    let (view, window) = try showPage()
    defer { window.isHidden = true }
    let page = try XCTUnwrap(view.pdfView.currentPage)
    var presses: [String] = []
    view.onMarkerPress.onEventSent = { if let id = $0["id"] as? String { presses.append(id) } }
    var hidden = marker("hidden", x: 400, y: 600, pressable: false)
    hidden.removeValue(forKey: "accessibilityLabel")
    try view.loadMarkers(from: json([marker("bottom", x: 400, y: 200), hidden,
                                     marker("right", x: 600, y: 800), marker("left", x: 200, y: 800),
                                     marker("inert", x: 400, y: 500, pressable: false)]))
    let overlay = try XCTUnwrap(view.markerLayer?.overlay)
    let elements = try XCTUnwrap(overlay.accessibilityElements as? [UIAccessibilityElement])
    XCTAssertEqual(elements.compactMap(\.accessibilityLabel), ["left", "right", "inert", "bottom"])
    XCTAssertTrue(elements[0].accessibilityTraits.contains(.button))
    XCTAssertFalse(elements[2].accessibilityTraits.contains(.button))
    XCTAssertTrue(elements[0].accessibilityActivate())
    XCTAssertEqual(presses, ["left"])
    XCTAssertFalse(elements[2].accessibilityActivate())
    let center = screenPoint(CGPoint(x: 200, y: 800), page: page, in: view)
    XCTAssertTrue(elements[0].accessibilityFrameInContainerSpace.contains(center))
    XCTAssertGreaterThanOrEqual(elements[0].accessibilityFrameInContainerSpace.width, 44)
    XCTAssertGreaterThanOrEqual(elements[0].accessibilityFrameInContainerSpace.height, 44)
  }

  @MainActor func testMarkerPropChangesDoNotInterruptInkAndMarkersLoadBeforeSource() throws {
    let view = ExpoPdfMarkupView(appContext: nil)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
    let controller = UIViewController()
    window.rootViewController = controller
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    view.frame = controller.view.bounds
    controller.view.addSubview(view)
    let document = try InkRenderHarness.blankDocument(size: CGSize(width: 800, height: 1000))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let first = dir.appendingPathComponent("first.pdf")
    let second = dir.appendingPathComponent("second.pdf")
    XCTAssertTrue(document.write(to: first))
    XCTAssertTrue(document.write(to: second))
    try view.loadMarkers(from: json([marker("initial", x: 400, y: 500)]))
    view.loadPdf(from: first.path)
    view.layoutIfNeeded()
    view.pdfView.layoutDocumentView()
    let page = try XCTUnwrap(view.pdfView.currentPage)
    let center = screenPoint(CGPoint(x: 400, y: 500), page: page, in: view)
    XCTAssertTrue(view.beginMarkerTouch(at: center))
    XCTAssertTrue(view.finishMarkerTouch(at: center, commit: true))
    view.setAnnotationMode("ink")
    let overlay = try XCTUnwrap(view.inkOverlayView)
    overlay.onBegan?(CGPoint(x: center.x - 30, y: center.y))
    try view.loadMarkers(from: json([marker("updated", x: 400, y: 500)]))
    overlay.onMoved?(CGPoint(x: center.x + 30, y: center.y))
    overlay.onEnded?()
    XCTAssertEqual(AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations())?.annotations.count, 1)
    view.loadPdf(from: second.path)
    view.pdfView.layoutDocumentView()
    let newPage = try XCTUnwrap(view.pdfView.currentPage)
    let newCenter = screenPoint(CGPoint(x: 400, y: 500), page: newPage, in: view)
    XCTAssertTrue(view.beginMarkerTouch(at: newCenter))
    var presses: [String] = []
    view.onMarkerPress.onEventSent = { if let id = $0["id"] as? String { presses.append(id) } }
    XCTAssertTrue(view.finishMarkerTouch(at: newCenter, commit: true))
    XCTAssertEqual(presses, ["updated"])
  }

  private func json(_ markers: [[String: Any]]) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: ["version": 1, "markers": markers])
    return try XCTUnwrap(String(data: data, encoding: .utf8))
  }

  private func marker(_ id: String, page: Int = 0, x: CGFloat, y: CGFloat, size: CGFloat = 28,
                      pressable: Bool = true, movable: Bool = false) -> [String: Any] {
    ["id": id, "page": page, "point": ["x": x, "y": y], "color": "#204080", "size": size,
     "pressable": pressable, "movable": movable, "accessibilityLabel": id]
  }

  @MainActor private func showPage(mode: String = "continuous") throws -> (ExpoPdfMarkupView, UIWindow) {
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 800, height: 1000))
    let data = renderer.pdfData { context in
      context.beginPage()
      context.beginPage()
    }
    let document = try XCTUnwrap(PDFDocument(data: data))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
    let controller = UIViewController()
    window.rootViewController = controller
    window.makeKeyAndVisible()
    let view = ExpoPdfMarkupView(appContext: nil)
    view.frame = controller.view.bounds
    controller.view.addSubview(view)
    view.setDisplayMode(mode)
    view.pdfView.document = document
    view.layoutIfNeeded()
    view.pdfView.layoutDocumentView()
    return (view, window)
  }

  @MainActor private func screenPoint(_ point: CGPoint, page: PDFPage, in view: ExpoPdfMarkupView) -> CGPoint {
    let native = point.applying(AnnotationCoordinates(page: page).visibleToNative)
    return view.convert(view.pdfView.convert(native, from: page), from: view.pdfView)
  }
}

private final class MarkerTestTap: UITapGestureRecognizer {
  var point: CGPoint = .zero
  override func location(in _: UIView?) -> CGPoint {
    point
  }
}

private final class MarkerTestPan: UIPanGestureRecognizer {
  var point: CGPoint = .zero
  var suppliedState: UIGestureRecognizer.State = .began
  override var state: UIGestureRecognizer.State {
    get { suppliedState }
    set { suppliedState = newValue }
  }

  override func location(in _: UIView?) -> CGPoint {
    point
  }
}
