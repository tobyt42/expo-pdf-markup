@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

final class ReadOnlyAnnotationTests: XCTestCase {
  @MainActor func testReadOnlyChangesAndDrawingEmitOnlyTheEditableSet() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let view = harness.view
    var events: [String] = []
    view.onAnnotationsChanged.onEventSent = { if let json = $0["annotations"] as? String { events.append(json) } }

    let editable = markup("shared", x: 100, y: 200)
    let readOnly = markup("shared", x: 300, y: 400)
    view.loadAnnotations(from: json([editable]))
    view.loadReadOnlyAnnotations(from: json([readOnly, markup("shared", x: 120, y: 400)]))
    view.setReadOnlyAnnotationsOpacity(0.5)
    XCTAssertTrue(events.isEmpty)

    _ = try harness.render(zoom: 1, centeredOn: CGPoint(x: 300, y: 400))
    view.setAnnotationMode("ink")
    let overlay = try XCTUnwrap(view.inkOverlayView)
    try overlay.onBegan?(harness.displayPoint(of: CGPoint(x: 200, y: 300)))
    view.loadReadOnlyAnnotations(from: json([readOnly]))
    try overlay.onMoved?(harness.displayPoint(of: CGPoint(x: 300, y: 300)))
    overlay.onEnded?()

    XCTAssertEqual(events.count, 1)
    let emitted = try XCTUnwrap(AnnotationSerializer.deserialize(from: XCTUnwrap(events.first))).annotations
    XCTAssertEqual(emitted.count, 2)
    XCTAssertEqual(emitted.first?.bounds, editable.bounds)
    XCTAssertEqual(emitted.last?.type, "ink")

    view.loadReadOnlyAnnotations(from: "invalid JSON")
    view.loadReadOnlyAnnotations(from: nil)
    XCTAssertEqual(events.count, 1)
    XCTAssertEqual(AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations())?.annotations, emitted)
  }

  @MainActor func testToolsIgnoreReadOnlyAnnotationsIncludingSameID() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let view = harness.view
    var events: [String] = []
    view.onAnnotationsChanged.onEventSent = { if let json = $0["annotations"] as? String { events.append(json) } }
    var requestedModes: [String] = []
    view.useJsTextDialog = true
    view.onTextInputRequested.onEventSent = { if let mode = $0["mode"] as? String { requestedModes.append(mode) } }

    let editable = markup("shared", x: 100, y: 200)
    let readOnly = markup("shared", x: 300, y: 400)
    var editableText = text("text", x: 100, y: 500)
    let readOnlyText = text("text", x: 300, y: 500)
    view.loadAnnotations(from: json([editable, editableText]))
    view.loadReadOnlyAnnotations(from: json([readOnly, readOnlyText, editable, editableText]))
    _ = try harness.render(zoom: 1, centeredOn: CGPoint(x: 300, y: 400))

    let tap = ReadOnlyTestTap()
    view.setAnnotationMode("eraser")
    tap.point = try pdfPoint(harness, CGPoint(x: 340, y: 420))
    view.handleEraserTap(tap)
    XCTAssertTrue(events.isEmpty)

    view.setAnnotationMode("move")
    let pan = ReadOnlyTestPan()
    try move(pan, in: harness, from: CGPoint(x: 340, y: 420), to: CGPoint(x: 370, y: 450))
    XCTAssertTrue(events.isEmpty)
    try move(pan, in: harness, from: CGPoint(x: 140, y: 220), to: CGPoint(x: 170, y: 250)) {
      view.setReadOnlyAnnotationsOpacity(0.7)
      XCTAssertTrue(events.isEmpty)
    }
    XCTAssertEqual(events.count, 1)
    let moved = try XCTUnwrap(emittedModels(events).first { $0.id == "shared" }?.bounds)
    XCTAssertEqual(moved.x, 130, accuracy: 0.1)
    XCTAssertEqual(moved.y, 230, accuracy: 0.1)

    view.setAnnotationMode("eraser")
    tap.point = try pdfPoint(harness, CGPoint(x: 170, y: 250))
    view.handleEraserTap(tap)
    XCTAssertEqual(events.count, 2)
    XCTAssertEqual(try emittedModels(events).map(\.id), ["text"])

    view.setAnnotationMode("text")
    tap.point = try pdfPoint(harness, CGPoint(x: 340, y: 520))
    view.handleTextTap(tap)
    XCTAssertEqual(requestedModes, ["create"])
    view.provideTextInput(text: nil)
    tap.point = try pdfPoint(harness, CGPoint(x: 140, y: 520))
    view.handleTextTap(tap)
    XCTAssertEqual(requestedModes, ["create", "edit"])
    view.provideTextInput(text: "Edited")
    XCTAssertEqual(events.count, 3)
    editableText.contents = "Edited"
    XCTAssertEqual(try emittedModels(events).map(\.id), [editableText.id])
    XCTAssertEqual(try emittedModels(events).first?.contents, editableText.contents)

    // Swapping both sets in either prop order never writes, and the previous read-only
    // text is now editable, without confusing its identical ID with the other set.
    let oldEditable = view.serializeCurrentAnnotations()
    view.loadReadOnlyAnnotations(from: oldEditable)
    view.loadAnnotations(from: json([readOnly, readOnlyText]))
    XCTAssertEqual(events.count, 3)
    tap.point = try pdfPoint(harness, CGPoint(x: 340, y: 520))
    view.handleTextTap(tap)
    XCTAssertEqual(requestedModes.last, "edit")
    view.provideTextInput(text: nil)
  }

  @MainActor func testReadOnlyInkUnderEveryEditableTypeAcrossPageLayouts() throws {
    let media = CGSize(width: 600, height: 800)
    let crop = CGRect(x: 30, y: 50, width: 540, height: 700)
    for (box, rotation, mode) in [(CGRect(origin: .zero, size: media), 0, "continuous"),
                                  (crop, 90, "continuous"), (crop, 270, "book")] {
      let document = try InkRenderHarness.blankDocument(media: media, crop: box, rotation: rotation)
      let harness = try InkRenderHarness(document: document)
      defer { harness.tearDown() }
      harness.view.setDisplayMode(mode)
      let underline = shape("underline", x: 300, y: 400, color: "#000000", type: "underline")
      var stamp = shape("stamp", x: 380, y: 380, color: "#000000", type: "stamp")
      stamp.text = "🎵"
      let editable = [shape("highlight", x: 140, y: 380, color: "#00FF00", type: "highlight"),
                      text("text", x: 220, y: 380), underline, stamp]
      harness.view.loadAnnotations(from: json(editable))
      harness.view.loadReadOnlyAnnotations(from: json([ink("background", from: 100, to: 480, y: 400, width: 60)]))
      let image = try harness.render(zoom: 1, centeredOn: CGPoint(x: 300, y: 400))
      attach(image, name: "Layer order rotation \(rotation) \(mode)")
      let highlight = try pixel(harness, image: image, point: CGPoint(x: 170, y: 400))
      XCTAssertGreaterThan(highlight[1], 70, "\(rotation)/\(mode): editable highlight should paint over red ink")
      XCTAssertLessThan(highlight[0], 200, "\(rotation)/\(mode): highlight must attenuate red")
      for model in editable.dropFirst() {
        let bounds = try XCTUnwrap(model.bounds?.cgRect)
        let region = model.type == "underline" ? bounds.insetBy(dx: 0, dy: -2) : bounds
        XCTAssertGreaterThan(try darkPixels(image, in: harness.pixelRect(of: region)), 4,
                             "\(model.type), rotation \(rotation)/\(mode) must remain visible over read-only ink")
      }
    }
  }

  @MainActor func testOpacityFadesAllTypesAndDuplicateIDsAndInvalidJSONClears() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let view = harness.view
    var stamp = shape("duplicate", x: 390, y: 420, color: "#000000", type: "stamp")
    stamp.text = "🎵"
    let marks = [
      ink("duplicate", from: 100, to: 160, y: 420, width: 8),
      shape("duplicate", x: 175, y: 410, color: "#FF0000", type: "highlight"),
      text("duplicate", x: 250, y: 410),
      shape("duplicate", x: 320, y: 420, color: "#000000", type: "underline"),
      stamp,
    ]
    view.loadReadOnlyAnnotations(from: json(marks))
    let center = CGPoint(x: 300, y: 420)
    let full = try harness.render(zoom: 1, centeredOn: center)
    assertTrackedTiles(in: harness)
    view.setReadOnlyAnnotationsOpacity(0.35)
    let faded = try snapshotAfterChange(view)
    assertTrackedTiles(in: harness)
    view.setReadOnlyAnnotationsOpacity(-2)
    let hidden = try snapshotAfterChange(view)
    assertTrackedTiles(in: harness)
    view.setReadOnlyAnnotationsOpacity(2)
    let restored = try snapshotAfterChange(view)
    assertTrackedTiles(in: harness)
    view.loadReadOnlyAnnotations(from: "invalid")
    let cleared = try snapshotAfterChange(view)
    assertTrackedTiles(in: harness)
    attach(full, name: "All read-only annotation types at opacity 1")
    attach(faded, name: "All read-only annotation types at opacity 0.35")
    attach(cleared, name: "Unreadable JSON clears read-only layer")

    let regions = [CGRect(x: 95, y: 410, width: 70, height: 20),
                   CGRect(x: 175, y: 410, width: 60, height: 40),
                   CGRect(x: 250, y: 410, width: 60, height: 40),
                   CGRect(x: 320, y: 417, width: 60, height: 6),
                   CGRect(x: 390, y: 420, width: 60, height: 40)]
    for (index, region) in regions.enumerated() {
      let pixels = try harness.pixelRect(of: region)
      let fullCoverage = try coverage(full, in: pixels)
      let fadedCoverage = try coverage(faded, in: pixels)
      let clearedCoverage = try coverage(cleared, in: pixels)
      XCTAssertGreaterThan(fullCoverage, 10, "duplicate-ID mark \(index) must appear")
      XCTAssertEqual(fadedCoverage / fullCoverage, 0.35, accuracy: 0.15, "opacity for \(index)")
      XCTAssertLessThan(clearedCoverage, 10, "invalid JSON clears mark \(index)")
      XCTAssertLessThan(try coverage(hidden, in: pixels), 10, "negative opacity clamps to zero")
      XCTAssertEqual(try coverage(restored, in: pixels), fullCoverage, accuracy: fullCoverage * 0.05,
                     "opacity above one clamps to one")
    }

    view.loadReadOnlyAnnotations(from: json([ink("sharp", from: 200, to: 400, y: 420, width: 2)]))
    view.setReadOnlyAnnotationsOpacity(1)
    let zoomed = try harness.render(zoom: 4, centeredOn: center)
    assertTrackedTiles(in: harness)
    attach(zoomed, name: "Read-only ink at 4x zoom")
    let probe = try harness.pixelRect(of: CGRect(x: 280, y: 412, width: 40, height: 16))
    let profile = try InkSharpness.measure(zoomed, region: probe, stroke: .horizontal)
    XCTAssertGreaterThan(profile.samples, 10)
    XCTAssertLessThan(profile.edgeWidth, 2)
  }

  @MainActor func testReadOnlyChangesDuringAreaMarkupDragDoNotCancelIt() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let view = harness.view
    _ = try harness.render(zoom: 1, centeredOn: CGPoint(x: 300, y: 300))
    view.setAnnotationMode("highlight")
    let overlay = try XCTUnwrap(view.markupOverlayView)
    try overlay.onBegan?(harness.displayPoint(of: CGPoint(x: 200, y: 300)))
    view.loadReadOnlyAnnotations(from: json([markup("read-only", x: 200, y: 300)]))
    view.setReadOnlyAnnotationsOpacity(0.5)
    try overlay.onMoved?(harness.displayPoint(of: CGPoint(x: 300, y: 340)))
    overlay.onEnded?()
    let models = try XCTUnwrap(AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations())).annotations
    XCTAssertEqual(models.count, 1)
    XCTAssertEqual(models.first?.type, "highlight")
    let bounds = try XCTUnwrap(models.first?.bounds)
    XCTAssertEqual(bounds.x, 200, accuracy: 0.1)
    XCTAssertEqual(bounds.y, 300, accuracy: 0.1)
    XCTAssertEqual(bounds.width, 100, accuracy: 0.1)
    XCTAssertEqual(bounds.height, 40, accuracy: 0.1)
  }

  @MainActor func testReadOnlyChangesPreserveZoomScrollAndPage() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let view = harness.view
    _ = try harness.render(zoom: 2, centeredOn: CGPoint(x: 350, y: 300))
    let scale = view.pdfView.scaleFactor
    let scroll = try XCTUnwrap(view.pdfScrollView)
    let offset = scroll.contentOffset
    let currentPage = view.pdfView.currentPage

    view.loadReadOnlyAnnotations(from: json([markup("read-only", x: 300, y: 300)]))
    view.setReadOnlyAnnotationsOpacity(0.7)
    view.loadReadOnlyAnnotations(from: json([markup("replacement", x: 350, y: 300)]))
    view.loadReadOnlyAnnotations(from: nil)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    XCTAssertEqual(view.pdfView.scaleFactor, scale, accuracy: 0.001)
    XCTAssertEqual(scroll.contentOffset.x, offset.x, accuracy: 0.1)
    XCTAssertEqual(scroll.contentOffset.y, offset.y, accuracy: 0.1)
    XCTAssertTrue(view.pdfView.currentPage === currentPage)
  }

  @MainActor func testReadOnlyGivenBeforeLoadingIsReappliedOnSourceChange() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let view = harness.view
    view.pdfView.document = nil
    view.loadReadOnlyAnnotations(from: json([ink("stored", from: 200, to: 400, y: 420, width: 10)]))
    let data = try XCTUnwrap(harness.document.dataRepresentation())
    let urls = (0 ..< 2).map { _ in
      FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
    }
    defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }

    for url in urls {
      try data.write(to: url)
      view.loadPdf(from: url.path)
      view.layoutIfNeeded()
      view.pdfView.layoutDocumentView()
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6))
      let page = try XCTUnwrap(view.pdfView.currentPage)
      let visible = CGRect(x: 280, y: 410, width: 40, height: 20)
      let native = visible.applying(AnnotationCoordinates(page: page).visibleToNative)
      let display = view.convert(view.pdfView.convert(native, from: page), from: view.pdfView)
      let region = display.applying(CGAffineTransform(scaleX: UIScreen.main.scale, y: UIScreen.main.scale))
      let image = try InkSharpness.snapshot(view)
      XCTAssertGreaterThan(try coverage(image, in: region), 50)
      XCTAssertTrue(try XCTUnwrap(AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations()))
        .annotations.isEmpty)
    }
  }

  /// A stale annotation tile can continue drawing even after the set is cleared.
  @MainActor private func assertTrackedTiles(in harness: InkRenderHarness, file: StaticString = #filePath,
                                             line: UInt = #line) {
    for overlay in harness.inkOverlays {
      XCTAssertEqual(Set((overlay.layer.sublayers ?? []).map(ObjectIdentifier.init)),
                     Set(overlay.tileLayers.map(ObjectIdentifier.init)),
                     "Every light-page tile must be owned by the annotation cache", file: file, line: line)
    }
  }

  @MainActor private func snapshotAfterChange(_ view: ExpoPdfMarkupView) throws -> CGImage {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
    return try InkSharpness.snapshot(view)
  }

  private func attach(_ image: CGImage, name: String) {
    let attachment = XCTAttachment(image: UIImage(cgImage: image))
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  @MainActor private func pdfPoint(_ harness: InkRenderHarness, _ visiblePoint: CGPoint) throws -> CGPoint {
    let page = try XCTUnwrap(harness.document.page(at: 0))
    let nativePoint = visiblePoint.applying(AnnotationCoordinates(page: page).visibleToNative)
    return harness.view.pdfView.convert(nativePoint, from: page)
  }

  @MainActor private func move(_ pan: ReadOnlyTestPan, in harness: InkRenderHarness, from start: CGPoint,
                               to end: CGPoint, duringMove: () -> Void = {}) throws {
    pan.point = try pdfPoint(harness, start)
    pan.suppliedState = .began
    harness.view.handleMovePan(pan)
    duringMove()
    pan.point = try pdfPoint(harness, end)
    pan.suppliedState = .changed
    harness.view.handleMovePan(pan)
    pan.suppliedState = .ended
    harness.view.handleMovePan(pan)
  }

  private func emittedModels(_ events: [String]) throws -> [AnnotationModel] {
    try XCTUnwrap(AnnotationSerializer.deserialize(from: XCTUnwrap(events.last))).annotations
  }

  @MainActor private func pixel(_ harness: InkRenderHarness, image: CGImage, point: CGPoint) throws -> [UInt8] {
    let rect = try harness.pixelRect(of: CGRect(origin: point, size: .zero))
    let data = try pixelBytes(image)
    let start = (Int(rect.midY) * image.width + Int(rect.midX)) * 4
    return Array(data[start ..< start + 3])
  }

  private func darkPixels(_ image: CGImage, in rect: CGRect) throws -> Int {
    try regionPixels(image, in: rect).filter { $0.allSatisfy { $0 < 150 } }.count
  }

  private func coverage(_ image: CGImage, in rect: CGRect) throws -> CGFloat {
    try CGFloat(regionPixels(image, in: rect).reduce(0) { $0 + (255 - Int($1.min() ?? 255)) })
  }

  private func regionPixels(_ image: CGImage, in rect: CGRect) throws -> [[UInt8]] {
    let pixels = try pixelBytes(image)
    let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard !area.isNull else { return [] }
    return (Int(area.minY) ..< Int(area.maxY)).flatMap { y in
      (Int(area.minX) ..< Int(area.maxX)).map { x in
        let offset = (y * image.width + x) * 4
        return Array(pixels[offset ..< offset + 3])
      }
    }
  }

  private func pixelBytes(_ image: CGImage) throws -> [UInt8] {
    let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = try XCTUnwrap(context.data).bindMemory(to: UInt8.self, capacity: image.width * image.height * 4)
    return Array(UnsafeBufferPointer(start: data, count: image.width * image.height * 4))
  }

  private func shape(_ id: String, x: CGFloat, y: CGFloat, color: String, type: String) -> AnnotationModel {
    AnnotationModel(id: id, type: type, page: 0, color: color,
                    bounds: AnnotationBounds(CGRect(x: x, y: y, width: 60, height: 40)), createdAt: 123)
  }

  private func text(_ id: String, x: CGFloat, y: CGFloat) -> AnnotationModel {
    var model = shape(id, x: x, y: y, color: "#000000", type: "text")
    model.contents = "Hi"
    model.fontSize = 28
    return model
  }

  private func ink(_ id: String, from start: CGFloat, to end: CGFloat, y: CGFloat, width: CGFloat) -> AnnotationModel {
    AnnotationModel(id: id, type: "ink", page: 0, color: "#FF0000", lineWidth: width,
                    paths: [[["x": start, "y": y], ["x": end, "y": y]]], createdAt: 123)
  }

  private func markup(_ id: String, x: CGFloat, y: CGFloat) -> AnnotationModel {
    AnnotationModel(id: id, type: "highlight", page: 0, color: "#FF0000",
                    bounds: AnnotationBounds(CGRect(x: x, y: y, width: 80, height: 40)), createdAt: 123)
  }

  private func json(_ models: [AnnotationModel]) -> String {
    AnnotationSerializer.serialize(AnnotationsData(annotations: models))!
  }
}

private final class ReadOnlyTestTap: UITapGestureRecognizer {
  var point = CGPoint.zero
  override func location(in _: UIView?) -> CGPoint {
    point
  }
}

private final class ReadOnlyTestPan: UIPanGestureRecognizer {
  var point = CGPoint.zero
  var suppliedState: UIGestureRecognizer.State = .possible
  override var state: UIGestureRecognizer.State {
    get { suppliedState }
    set { suppliedState = newValue }
  }

  override func location(in _: UIView?) -> CGPoint {
    point
  }
}
