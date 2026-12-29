@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

final class PagePressTests: XCTestCase {
  @MainActor func testSingleTapReportsVisiblePagePoint() throws {
    let (view, window) = try showPage()
    let page = try XCTUnwrap(view.pdfView.currentPage)
    defer { window.isHidden = true }
    let events = recordPresses(view)
    let tap = PagePressTestTap()
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 180, y: 200), from: page)
    recognizePress(view, tap: tap)

    XCTAssertEqual(events().count, 1)
    let event = try XCTUnwrap(events().first)
    XCTAssertEqual(event["page"] as? Int, 0)
    try assertPoint(event, x: 180, y: 200)
  }

  @MainActor func testDelayedPressRetainsOriginalPageAndPointWhenViewMoves() throws {
    let (view, window) = try showPage(mode: "book", pageCount: 3)
    let firstPage = try XCTUnwrap(view.pdfView.currentPage)
    defer { window.isHidden = true }
    let events = recordPresses(view)
    let tap = PagePressTestTap()
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 400, y: 500), from: firstPage)
    XCTAssertTrue(view.preparePagePress(at: tap.suppliedLocation))

    view.goToPage(1)
    view.pdfView.scaleFactor *= 1.5
    view.pdfView.layoutDocumentView()
    view.handlePagePressGesture(tap)

    XCTAssertEqual(events().count, 1)
    XCTAssertEqual(events().first?["page"] as? Int, 0)
    try assertPoint(events().first, x: 400, y: 500)
  }

  @MainActor func testBookTapCrossingEdgeBoundaryConsumesPressButKeyTurnDoesNot() throws {
    let (view, window) = try showPage(mode: "book", pageCount: 3)
    defer { window.isHidden = true }
    let events = recordPresses(view)
    let tap = PagePressTestTap()
    let edgeBoundary = view.bounds.width - view.bookEdgeZoneWidth
    let start = CGPoint(x: edgeBoundary - 1, y: view.bounds.midY)
    tap.suppliedLocation = view.pdfView.convert(start, from: view)
    XCTAssertTrue(view.preparePagePress(at: tap.suppliedLocation))

    // The tiny movement is still a tap, but the book handler sees the release inside the edge.
    view.handleBookTap(at: CGPoint(x: edgeBoundary + 1, y: start.y))
    view.handlePagePressGesture(tap)
    XCTAssertTrue(events().isEmpty)
    XCTAssertEqual(try view.pdfView.document?.index(for: XCTUnwrap(view.pdfView.currentPage)), 1)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))

    let secondPage = try XCTUnwrap(view.pdfView.currentPage)
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 400, y: 500), from: secondPage)
    XCTAssertTrue(view.preparePagePress(at: tap.suppliedLocation))
    XCTAssertTrue(view.turnBookPage(.next, from: .key))
    view.handlePagePressGesture(tap)
    XCTAssertEqual(events().count, 1)
    XCTAssertEqual(events().first?["page"] as? Int, 1)
    try assertPoint(events().first, x: 400, y: 500)
  }

  @MainActor func testDelayedPressIsDiscardedWhenDocumentChanges() throws {
    let (view, window) = try showPage()
    let page = try XCTUnwrap(view.pdfView.currentPage)
    defer { window.isHidden = true }
    let events = recordPresses(view)
    let tap = PagePressTestTap()
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 400, y: 500), from: page)
    XCTAssertTrue(view.preparePagePress(at: tap.suppliedLocation))
    view.pdfView.document = try AnnotationTestFixture.document()
    view.handlePagePressGesture(tap)
    XCTAssertTrue(events().isEmpty)
  }

  @MainActor func testRecognizerResetDiscardsUnrecognizedPress() throws {
    let (view, window) = try showPage()
    let page = try XCTUnwrap(view.pdfView.currentPage)
    defer { window.isHidden = true }
    let events = recordPresses(view)
    let first = view.pdfView.convert(CGPoint(x: 180, y: 200), from: page)
    XCTAssertTrue(view.preparePagePress(at: first))
    view.pagePressGesture.reset()
    let tap = PagePressTestTap()
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 400, y: 500), from: page)
    recognizePress(view, tap: tap)
    XCTAssertEqual(events().count, 1)
    try assertPoint(events().first, x: 400, y: 500)
  }

  @MainActor func testCroppedRotatedAndZoomedPagePressCoordinates() throws {
    let cases: [(rotation: Int, native: CGPoint)] = [
      (0, CGPoint(x: 360, y: 380)),
      (90, CGPoint(x: 400, y: 340)),
      (180, CGPoint(x: 440, y: 620)),
      (270, CGPoint(x: 400, y: 660)),
    ]
    for mode in ["continuous", "book"] {
      for (rotation, native) in cases {
        let (view, window) = try showPage(crop: AnnotationTestFixture.crop, rotation: rotation, mode: mode)
        let page = try XCTUnwrap(view.pdfView.currentPage)
        defer { window.isHidden = true }
        view.edgeTapsTurnPages = false
        let events = recordPresses(view)
        let tap = PagePressTestTap()
        tap.suppliedLocation = view.pdfView.convert(native, from: page)
        recognizePress(view, tap: tap)
        try assertPoint(events().first, x: 260, y: 300)

        // Zoom and scroll, keeping the near-centre test point on-screen.
        let originalScale = view.pdfView.scaleFactor
        view.pdfView.scaleFactor *= 1.5
        view.pdfView.layoutDocumentView()
        XCTAssertGreaterThan(view.pdfView.scaleFactor, originalScale)
        tap.suppliedLocation = view.pdfView.convert(native, from: page)
        XCTAssertTrue(view.pdfView.bounds.contains(tap.suppliedLocation), "Test point must be visible")
        recognizePress(view, tap: tap)
        XCTAssertEqual(events().count, 2, "\(mode), rotation \(rotation)")
        try assertPoint(events().last, x: 260, y: 300)
      }
    }
  }

  @MainActor func testBookEdgeTapToggleAndSwipe() throws {
    let (view, window) = try showPage(mode: "book", pageCount: 3)
    let firstPage = try XCTUnwrap(view.pdfView.currentPage)
    defer { window.isHidden = true }
    let events = recordPresses(view)
    var changedPages: [Int] = []
    view.onPageChanged.onEventSent = { if let page = $0["page"] as? Int { changedPages.append(page) } }
    let tap = PagePressTestTap()
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 740, y: 500), from: firstPage)

    XCTAssertTrue(view.edgeTapsTurnPages)
    recognizePress(view, tap: tap)
    XCTAssertEqual(events().count, 0)
    view.handleBookTap(at: view.convert(tap.suppliedLocation, from: view.pdfView))
    XCTAssertEqual(changedPages, [1])
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))

    view.edgeTapsTurnPages = false
    let secondPage = try XCTUnwrap(view.pdfView.currentPage)
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 740, y: 500), from: secondPage)
    let edgeLocation = view.convert(tap.suppliedLocation, from: view.pdfView)
    XCTAssertNil(view.bookEdgeTurn(at: edgeLocation), "PDFKit may zoom on the edge now")
    view.handleBookTap(at: edgeLocation)
    recognizePress(view, tap: tap)
    XCTAssertEqual(changedPages, [1])
    XCTAssertEqual(events().count, 1)
    XCTAssertEqual(events().first?["page"] as? Int, 1)
    try assertPoint(events().first, x: 740, y: 500)

    view.endBookSwipe(translationX: -180, velocityX: -600)
    XCTAssertEqual(changedPages, [1, 2])
    XCTAssertEqual(events().count, 1)
  }

  @MainActor func testNonTapGesturesAndActiveToolDoNotReportPagePress() throws {
    let (view, window) = try showPage()
    let page = try XCTUnwrap(view.pdfView.currentPage)
    defer { window.isHidden = true }
    let events = recordPresses(view)
    let tap = PagePressTestTap()
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 400, y: 500), from: page)

    // UIKit fails the single-tap recognizer for a double-tap. This is the live recognizers'
    // failure dependency; the tap handler receives no recognized single-tap in that case.
    XCTAssertEqual(view.pagePressDoubleTapGesture.numberOfTapsRequired, 2)
    XCTAssertTrue(view.gestureRecognizer(view.pagePressGesture, shouldRequireFailureOf: view.pagePressDoubleTapGesture))
    let pan = try XCTUnwrap(view.pdfScrollView?.panGestureRecognizer)
    XCTAssertTrue(view.gestureRecognizer(view.pagePressGesture, shouldRequireFailureOf: pan))
    tap.suppliedState = .failed
    recognizePress(view, tap: tap)
    tap.suppliedState = .cancelled
    recognizePress(view, tap: tap)
    XCTAssertEqual(events().count, 0)

    tap.suppliedState = .ended
    for mode in ["ink", "eraser", "highlight", "underline", "move", "text", "stamp"] {
      view.setAnnotationMode(mode)
      recognizePress(view, tap: tap)
      XCTAssertEqual(events().count, 0, mode)
    }
    view.setAnnotationMode("none")
    recognizePress(view, tap: tap)
    XCTAssertEqual(events().count, 1, "A plain tap still reports")
  }

  @MainActor func testTapsOutsideThePageAndOnLinksAreNotReported() throws {
    let (view, window) = try showPage()
    let page = try XCTUnwrap(view.pdfView.currentPage)
    defer { window.isHidden = true }
    let events = recordPresses(view)
    let tap = PagePressTestTap()
    tap.suppliedLocation = CGPoint(x: 200, y: 0)
    recognizePress(view, tap: tap)
    // Link on a synthetic test page, with the same PDFKit annotation type as an embedded link.
    let link = PDFAnnotation(
      bounds: CGRect(x: 300, y: 400, width: 200, height: 200), forType: .link, withProperties: nil
    )
    link.action = try PDFActionURL(url: XCTUnwrap(URL(string: "https://example.com")))
    page.addAnnotation(link)
    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 400, y: 500), from: page)
    recognizePress(view, tap: tap)
    XCTAssertEqual(events().count, 0)

    tap.suppliedLocation = view.pdfView.convert(CGPoint(x: 180, y: 200), from: page)
    recognizePress(view, tap: tap)
    XCTAssertEqual(events().count, 1)
  }

  @MainActor private func recognizePress(_ view: ExpoPdfMarkupView, tap: PagePressTestTap) {
    _ = view.preparePagePress(at: tap.suppliedLocation)
    view.handlePagePressGesture(tap)
  }

  private func assertPoint(_ event: [String: Any]?, x: CGFloat, y: CGFloat) throws {
    let point = try XCTUnwrap(event?["point"] as? [String: CGFloat])
    XCTAssertEqual(try XCTUnwrap(point["x"]), x, accuracy: 0.001)
    XCTAssertEqual(try XCTUnwrap(point["y"]), y, accuracy: 0.001)
  }

  @MainActor private func showPage(
    crop: CGRect = CGRect(x: 0, y: 0, width: 800, height: 1000),
    rotation: Int = 0,
    mode: String = "continuous",
    pageCount: Int = 1
  ) throws -> (ExpoPdfMarkupView, UIWindow) {
    let document: PDFDocument
    if pageCount == 1 {
      document = try AnnotationTestFixture.document(crop: crop, rotation: rotation)
    } else {
      let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 800, height: 1000))
      let data = renderer.pdfData { context in
        for _ in 0 ..< pageCount {
          context.beginPage()
        }
      }
      document = try XCTUnwrap(PDFDocument(data: data))
      for index in 0 ..< pageCount {
        let page = try XCTUnwrap(document.page(at: index))
        page.setBounds(crop, for: .cropBox)
        page.rotation = rotation
      }
    }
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

  private func recordPresses(_ view: ExpoPdfMarkupView) -> () -> [[String: Any]] {
    var events: [[String: Any]] = []
    view.onPagePress.onEventSent = { events.append($0) }
    return { events }
  }
}

private final class PagePressTestTap: UITapGestureRecognizer {
  var suppliedLocation: CGPoint = .zero
  var suppliedState: UIGestureRecognizer.State = .ended

  override var state: UIGestureRecognizer.State {
    get { suppliedState }
    set { suppliedState = newValue }
  }

  override func location(in _: UIView?) -> CGPoint {
    suppliedLocation
  }
}
