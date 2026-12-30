@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

final class DarkPagesTests: XCTestCase {
  func testSharedAnnotationColours() throws {
    struct Conversion: Decodable {
      let input: String
      let expected: String
    }
    let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "dark-page-colours", withExtension: "json"))
    let conversions = try JSONDecoder().decode([Conversion].self, from: Data(contentsOf: url))
    for conversion in conversions {
      XCTAssertEqual(DarkPageColor.convert(conversion.input), conversion.expected, conversion.input)
    }
  }

  @MainActor func testTranslucentAreaMarkupPreservesSourceAlphaInDarkPages() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let view = harness.view
    view.setDarkPages(true)
    _ = try harness.render(zoom: 1.5, centeredOn: CGPoint(x: 300, y: 400))
    view.annotationColor = "#4A126A80"
    view.setAnnotationMode("highlight")
    let overlay = try XCTUnwrap(view.markupOverlayView)
    try overlay.onBegan?(harness.displayPoint(of: CGPoint(x: 240, y: 380)))
    try overlay.onMoved?(harness.displayPoint(of: CGPoint(x: 360, y: 420)))
    let preview = try snapshot(view)
    try assertPixel(pixel(preview, harness: harness, at: CGPoint(x: 300, y: 400)), expected: SIMD3(71, 60, 78))
    overlay.onEnded?()
    let finished = try snapshot(view)
    try assertPixel(pixel(finished, harness: harness, at: CGPoint(x: 300, y: 400)), expected: SIMD3(71, 60, 78))
    let model = try XCTUnwrap(AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations())?.annotations.first)
    XCTAssertEqual(model.color, "#4A126A80")
    XCTAssertEqual(model.alpha, 0.5)

    let underline = AnnotationModel(id: "underline", type: "underline", page: 0, color: "#4A126A80",
                                    bounds: AnnotationBounds(x: 240, y: 450, width: 120, height: 20))
    view.loadReadOnlyAnnotations(from: json([underline]))
    view.setReadOnlyAnnotationsOpacity(0.5)
    let layered = try snapshot(view)
    try assertPixel(pixel(layered, harness: harness, at: CGPoint(x: 300, y: 450)), expected: SIMD3(71, 60, 78))
  }

  @MainActor func testSwitchPreservesViewAndDrawsPaperContentAndEmbeddedInk() throws {
    let size = CGSize(width: 600, height: 800)
    let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
      context.beginPage()
      UIColor.black.setFill()
      context.fill(CGRect(x: 250, y: 380, width: 100, height: 40))
    }
    let document = try XCTUnwrap(PDFDocument(data: data))
    let page = try XCTUnwrap(document.page(at: 0))
    let ink = PDFAnnotation(bounds: CGRect(x: 200, y: 450, width: 100, height: 20), forType: .ink, withProperties: nil)
    ink.color = .black
    let border = PDFBorder()
    border.lineWidth = 10
    ink.border = border
    let path = UIBezierPath()
    path.move(to: CGPoint(x: 10, y: 10))
    path.addLine(to: CGPoint(x: 90, y: 10))
    ink.add(path)
    page.addAnnotation(ink)
    let saved = try XCTUnwrap(document.dataRepresentation())
    let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
    try saved.write(to: source)
    defer { try? FileManager.default.removeItem(at: source) }
    let loaded = try XCTUnwrap(PDFDocument(url: source))
    let harness = try InkRenderHarness(document: loaded)
    defer { harness.tearDown() }
    let view = harness.view
    let light = try harness.render(zoom: 2, centeredOn: CGPoint(x: 300, y: 420))
    try assertPixel(pixel(light, harness: harness, at: CGPoint(x: 300, y: 400)), expected: SIMD3(0, 0, 0))
    try assertPixel(pixel(light, harness: harness, at: CGPoint(x: 240, y: 460)), expected: SIMD3(0, 0, 0))
    let offset = try XCTUnwrap(view.pdfScrollView).contentOffset
    let zoom = view.pdfView.scaleFactor
    let position = view.getPosition()
    let selectedPage = view.pdfView.currentPage
    view.setAnnotationMode("ink")
    var events = 0
    view.onAnnotationsChanged.onEventSent = { _ in events += 1 }
    view.onPageChanged.onEventSent = { _ in events += 1 }
    view.onLoadComplete.onEventSent = { _ in events += 1 }
    view.setDarkPages(true)
    let dark = try snapshot(view)
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 300, y: 400)), expected: SIMD3(231, 231, 231))
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 240, y: 460)), expected: SIMD3(231, 231, 231))
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 350, y: 460)), expected: SIMD3(24, 24, 24))
    attach(dark, name: "Dark page, embedded ink, 2x zoom")
    XCTAssertEqual(view.pdfView.scaleFactor, zoom, accuracy: 0.001)
    XCTAssertEqual(view.pdfScrollView?.contentOffset, offset)
    XCTAssertEqual(view.getPosition(), position)
    XCTAssertTrue(view.pdfView.currentPage === selectedPage)
    XCTAssertEqual(view.currentMode, "ink")
    XCTAssertEqual(events, 0)
    XCTAssertEqual(try Data(contentsOf: source), saved)
    view.setDarkPages(false)
    let restored = try snapshot(view)
    try assertPixel(pixel(restored, harness: harness, at: CGPoint(x: 300, y: 400)), expected: SIMD3(0, 0, 0))
    try assertPixel(pixel(restored, harness: harness, at: CGPoint(x: 350, y: 460)), expected: SIMD3(255, 255, 255))
    XCTAssertEqual(events, 0)
  }

  @MainActor func testAnnotationsAndDrawingKeepOriginalColoursAndHighlightsStayReadable() throws {
    let size = CGSize(width: 600, height: 800)
    let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
      context.beginPage()
      UIColor.black.setFill()
      context.fill(CGRect(x: 290, y: 380, width: 20, height: 40))
    }
    let harness = try InkRenderHarness(document: XCTUnwrap(PDFDocument(data: data)))
    defer { harness.tearDown() }
    let view = harness.view
    let black = ink("black", color: "#000000", y: 300)
    let purple = ink("purple", color: "#4A126A", y: 340)
    let light = ink("light", color: "#A9CDEF", y: 460)
    let highlight = AnnotationModel(id: "highlight", type: "highlight", page: 0, color: "#FFFF00",
                                    alpha: 0.5, bounds: AnnotationBounds(x: 220, y: 380, width: 160, height: 40))
    view.loadAnnotations(from: json([black, purple, highlight]))
    view.setDarkPages(true)
    let center = CGPoint(x: 300, y: 400)
    let dark = try harness.render(zoom: 1.5, centeredOn: center)
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 300, y: 300)), expected: SIMD3(237, 237, 237))
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 300, y: 340)), expected: SIMD3(213, 166, 240))
    let highlightedPaper = try pixel(dark, harness: harness, at: CGPoint(x: 250, y: 400))
    let highlightedContent = try pixel(dark, harness: harness, at: CGPoint(x: 300, y: 400))
    XCTAssertGreaterThanOrEqual(contrast(highlightedContent, highlightedPaper), 3)
    // The full rectangular corners, outside the native rounded-end overlay shape, are painted.
    let corner = try pixel(dark, harness: harness, at: CGPoint(x: 222, y: 382))
    assertPixel(corner, expected: highlightedPaper)
    attach(dark, name: "Dark annotations and rectangular highlight")

    view.loadReadOnlyAnnotations(from: json([light]))
    let layered = try snapshot(view)
    try assertPixel(pixel(layered, harness: harness, at: CGPoint(x: 300, y: 460)), expected: SIMD3(169, 205, 239))
    try assertPixel(pixel(layered, harness: harness, at: CGPoint(x: 222, y: 382)), expected: corner)
    XCTAssertGreaterThanOrEqual(try contrast(pixel(layered, harness: harness, at: CGPoint(x: 300, y: 400)),
                                             pixel(layered, harness: harness, at: CGPoint(x: 250, y: 400))), 3)
    attach(layered, name: "Dark read-only and editable annotations")

    view.setAnnotationMode("ink")
    view.annotationColor = "#4A126A"
    view.annotationLineWidth = 12
    var emitted: [String] = []
    view.onAnnotationsChanged.onEventSent = { if let json = $0["annotations"] as? String { emitted.append(json) } }
    let overlay = try XCTUnwrap(view.inkOverlayView)
    try overlay.onBegan?(harness.displayPoint(of: CGPoint(x: 240, y: 500)))
    try overlay.onMoved?(harness.displayPoint(of: CGPoint(x: 360, y: 500)))
    let preview = try snapshot(view)
    try assertPixel(pixel(preview, harness: harness, at: CGPoint(x: 300, y: 500)), expected: SIMD3(213, 166, 240))
    overlay.onEnded?()
    XCTAssertEqual(emitted.count, 1)
    let models = try XCTUnwrap(AnnotationSerializer.deserialize(from: XCTUnwrap(emitted.last))).annotations
    XCTAssertEqual(models.map(\.color), ["#000000", "#4A126A", "#FFFF00", "#4A126A"])
    let finished = try snapshot(view)
    try assertPixel(pixel(finished, harness: harness, at: CGPoint(x: 300, y: 500)), expected: SIMD3(213, 166, 240))
  }

  @MainActor func testDarkTextUnderlineAndStampRenderingIncludesEmojiInItsOwnColours() throws {
    let harness = try InkRenderHarness(document: InkRenderHarness.blankDocument())
    defer { harness.tearDown() }
    let underline = AnnotationModel(id: "underline", type: "underline", page: 0, color: "#000000",
                                    bounds: AnnotationBounds(x: 200, y: 390, width: 70, height: 20))
    let text = AnnotationModel(id: "text", type: "text", page: 0, color: "#4A126A",
                               bounds: AnnotationBounds(x: 200, y: 450, width: 70, height: 45), contents: "Hi", fontSize: 30)
    let stamp = AnnotationModel(id: "stamp", type: "stamp", page: 0, color: "#000000",
                                bounds: AnnotationBounds(x: 350, y: 450, width: 50, height: 50), text: "M")
    let emoji = AnnotationModel(id: "emoji", type: "stamp", page: 0, color: "#000000",
                                bounds: AnnotationBounds(x: 350, y: 330, width: 50, height: 50), text: "🟥")
    let readOnly = AnnotationModel(id: "readonly", type: "freeText", page: 0, color: "#A9CDEF",
                                   bounds: AnnotationBounds(x: 200, y: 330, width: 70, height: 45), contents: "Hi",
                                   fontSize: 30)
    harness.view.loadAnnotations(from: json([underline, text, stamp, emoji]))
    harness.view.loadReadOnlyAnnotations(from: json([readOnly]))
    let light = try harness.render(zoom: 1.5, centeredOn: CGPoint(x: 300, y: 420))
    harness.view.setDarkPages(true)
    let dark = try snapshot(harness.view)
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 235, y: 390)), expected: SIMD3(237, 237, 237))
    XCTAssertTrue(try containsColor(SIMD3(213, 166, 240), image: dark, harness: harness, region: XCTUnwrap(text.bounds).cgRect))
    XCTAssertTrue(try containsColor(SIMD3(237, 237, 237), image: dark, harness: harness, region: XCTUnwrap(stamp.bounds).cgRect))
    XCTAssertTrue(try containsColor(SIMD3(169, 205, 239), image: dark, harness: harness, region: XCTUnwrap(readOnly.bounds).cgRect))
    let emojiCenter = CGPoint(x: 375, y: 355)
    let originalEmojiColor = try pixel(light, harness: harness, at: emojiCenter)
    XCTAssertGreaterThan(originalEmojiColor.x, originalEmojiColor.y + 40)
    try assertPixel(pixel(dark, harness: harness, at: emojiCenter), expected: originalEmojiColor)
    attach(dark, name: "Dark text, underline, stamp, read-only text and unchanged emoji")
  }

  @MainActor private func containsColor(_ expected: SIMD3<Double>, image: CGImage, harness: InkRenderHarness,
                                        region: CGRect) throws -> Bool {
    let rect = try harness.pixelRect(of: region).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let pixels = try RGBAImage(image)
    for y in Int(rect.minY) ..< Int(rect.maxY) {
      for x in Int(rect.minX) ..< Int(rect.maxX) {
        let actual = pixels.rgb(x: x, y: y)
        if (0 ..< 3).allSatisfy({ abs(actual[$0] - expected[$0]) < 8 }) { return true }
      }
    }
    return false
  }

  @MainActor func testRotatedCroppedImageOnlyPageAndDarkMarkersInBookMode() throws {
    let media = CGSize(width: 600, height: 800)
    let image = UIGraphicsImageRenderer(size: media).image { context in
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: media))
      UIColor.black.setFill()
      context.fill(CGRect(x: 270, y: 370, width: 60, height: 60))
    }
    let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: media)).pdfData { context in
      context.beginPage()
      image.draw(in: CGRect(origin: .zero, size: media))
    }
    let document = try XCTUnwrap(PDFDocument(data: data))
    let page = try XCTUnwrap(document.page(at: 0))
    page.setBounds(CGRect(x: 30, y: 50, width: 540, height: 700), for: .cropBox)
    page.rotation = 90
    let reopened = try XCTUnwrap(PDFDocument(data: XCTUnwrap(document.dataRepresentation())))
    let harness = try InkRenderHarness(document: reopened)
    defer { harness.tearDown() }
    let view = harness.view
    view.setDisplayMode("book")
    view.setDarkPages(true)
    view.loadMarkers(from: """
    {"version":1,"markers":[
      {"id":"outline","page":0,"point":{"x":200,"y":270},"size":60,"color":"#4A126A","variant":"outlined"},
      {"id":"label","page":0,"point":{"x":530,"y":270},"size":60,"color":"#4A126A","label":"Go","text":"A"}
    ]}
    """)
    let dark = try harness.render(zoom: 1, centeredOn: CGPoint(x: 350, y: 270))
    attach(dark, name: "Dark 90-degree cropped image-only page in book mode, markers")
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 350, y: 270)), expected: SIMD3(231, 231, 231))
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 350, y: 350)), expected: SIMD3(24, 24, 24))
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 200, y: 270)), expected: SIMD3(24, 24, 24))
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 228, y: 270)), expected: SIMD3(213, 166, 240))
    try assertPixel(pixel(dark, harness: harness, at: CGPoint(x: 540, y: 280)), expected: SIMD3(213, 166, 240))
    XCTAssertTrue(try containsColor(SIMD3(0, 0, 0), image: dark, harness: harness,
                                    region: CGRect(x: 500, y: 240, width: 60, height: 60)))
    let marker = try XCTUnwrap(view.markerLayer?.overlay.appearances.first { $0.marker.id == "label" })
    let label = try XCTUnwrap(marker.labelBounds)
    let scale = try XCTUnwrap(view.window?.screen.scale)
    let rgb = try RGBAImage(dark).rgb(x: Int((label.minX + 3) * scale), y: Int((label.midY) * scale))
    assertPixel(rgb, expected: SIMD3(24, 24, 24))

    let position = view.getPosition()
    let offset = view.pdfScrollView?.contentOffset
    let scaleFactor = view.pdfView.scaleFactor
    var events = 0
    view.onAnnotationsChanged.onEventSent = { _ in events += 1 }
    view.onLoadComplete.onEventSent = { _ in events += 1 }
    view.onPageChanged.onEventSent = { _ in events += 1 }
    view.setDarkPages(false)
    let light = try snapshot(view)
    try assertPixel(pixel(light, harness: harness, at: CGPoint(x: 350, y: 270)), expected: SIMD3(0, 0, 0))
    XCTAssertEqual(view.getPosition(), position)
    XCTAssertEqual(view.pdfScrollView?.contentOffset, offset)
    XCTAssertEqual(view.pdfView.scaleFactor, scaleFactor)
    XCTAssertEqual(view.displayMode, "book")
    XCTAssertEqual(events, 0)
  }

  @MainActor func testDarkPagesUpdatesWhenReturningToAPreviouslyDisplayedPage() throws {
    let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 600, height: 800)).pdfData { context in
      for _ in 0 ..< 3 {
        context.beginPage()
      }
    }
    let harness = try InkRenderHarness(document: XCTUnwrap(PDFDocument(data: data)))
    defer { harness.tearDown() }
    let view = harness.view
    view.setDisplayMode("book")
    let center = CGPoint(x: 300, y: 400)
    let first = try harness.render(zoom: 1, centeredOn: center, page: 0)
    try assertPixel(RGBAImage(first).rgb(x: first.width / 2, y: first.height / 2), expected: SIMD3(255, 255, 255))
    _ = try harness.render(zoom: 1, centeredOn: center, page: 2)
    view.setDarkPages(true)
    let dark = try harness.render(zoom: 1, centeredOn: center, page: 0)
    try assertPixel(RGBAImage(dark).rgb(x: dark.width / 2, y: dark.height / 2), expected: SIMD3(24, 24, 24))
    _ = try harness.render(zoom: 1, centeredOn: center, page: 2)
    view.setDarkPages(false)
    let light = try harness.render(zoom: 1, centeredOn: center, page: 0)
    try assertPixel(RGBAImage(light).rgb(x: light.width / 2, y: light.height / 2), expected: SIMD3(255, 255, 255))
  }

  @MainActor func testTwoViewsCanUseDifferentPageAppearances() throws {
    let document = try InkRenderHarness.blankDocument()
    let harness = try InkRenderHarness(document: document)
    defer { harness.tearDown() }
    let first = harness.view
    let host = try XCTUnwrap(first.superview)
    let full = host.bounds
    first.frame = CGRect(x: 0, y: 0, width: full.width, height: full.height / 2)
    let second = ExpoPdfMarkupView(appContext: nil)
    second.frame = CGRect(x: 0, y: full.height / 2, width: full.width, height: full.height / 2)
    host.addSubview(second)
    defer { second.removeFromSuperview() }
    second.pdfView.document = try XCTUnwrap(PDFDocument(data: XCTUnwrap(document.dataRepresentation())))
    first.setDarkPages(true)
    first.layoutIfNeeded()
    second.layoutIfNeeded()
    let dark = try snapshot(first)
    let light = try snapshot(second)
    let darkPixels = try RGBAImage(dark)
    let lightPixels = try RGBAImage(light)
    assertPixel(darkPixels.rgb(x: dark.width / 2, y: dark.height / 2), expected: SIMD3(24, 24, 24))
    assertPixel(lightPixels.rgb(x: light.width / 2, y: light.height / 2), expected: SIMD3(255, 255, 255))
  }

  private func ink(_ id: String, color: String, y: CGFloat) -> AnnotationModel {
    AnnotationModel(id: id, type: "ink", page: 0, color: color, lineWidth: 12,
                    paths: [[["x": 240, "y": y], ["x": 360, "y": y]]])
  }

  private func json(_ annotations: [AnnotationModel]) -> String {
    AnnotationSerializer.serialize(AnnotationsData(annotations: annotations))!
  }

  private func contrast(_ first: SIMD3<Double>, _ second: SIMD3<Double>) -> Double {
    func luminance(_ value: SIMD3<Double>) -> Double {
      let channels = (0 ..< 3).map { index in
        let channel = value[index] / 255
        return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
      }
      return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
    }
    let a = luminance(first)
    let b = luminance(second)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }

  @MainActor private func snapshot(_ view: ExpoPdfMarkupView) throws -> CGImage {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
    return try InkSharpness.snapshot(view)
  }

  @MainActor private func pixel(_ image: CGImage, harness: InkRenderHarness, at point: CGPoint) throws -> SIMD3<Double> {
    let rectangle = try harness.pixelRect(of: CGRect(origin: point, size: .zero))
    return try RGBAImage(image).rgb(x: Int(rectangle.midX), y: Int(rectangle.midY))
  }

  private func assertPixel(_ actual: SIMD3<Double>, expected: SIMD3<Double>, file: StaticString = #filePath,
                           line: UInt = #line) {
    for index in 0 ..< 3 {
      XCTAssertEqual(actual[index], expected[index], accuracy: 5, file: file, line: line)
    }
  }

  private func attach(_ image: CGImage, name: String) {
    let attachment = XCTAttachment(image: UIImage(cgImage: image))
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
