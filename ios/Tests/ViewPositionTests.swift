@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

final class ViewPositionTests: XCTestCase {
  func testNoDocumentReturnsUnsuccessfulResults() {
    let view = ExpoPdfMarkupView(appContext: nil)
    let point = AnnotationPoint(x: 25, y: 25)
    let position = ViewPosition(page: 0, point: point, zoom: 1)
    var outcomes: [Bool] = []
    XCTAssertNil(view.getPosition())
    view.showPoint(page: 0, point: point, topInset: 0, animated: false) { outcomes.append($0) }
    view.restorePosition(position, animated: false) { outcomes.append($0) }
    XCTAssertEqual(outcomes, [false, false])
  }

  func testContinuousAndBookModeLandOnCurrentPageAtInsetWithoutChangingZoom() throws {
    for mode in ["continuous", "book"] {
      try withView(mode: mode) { view in
        XCTAssertEqual(try XCTUnwrap(view.getPosition()).zoom, 1, accuracy: 0.01)
        zoomIn(view)
        let zoom = try XCTUnwrap(view.getPosition()).zoom
        XCTAssertGreaterThan(zoom, 1.5)
        let scale = view.pdfView.scaleFactor
        let point = AnnotationPoint(x: 300, y: 420)
        try show(view, page: 0, point: point, topInset: 54)
        let page = try XCTUnwrap(view.pdfView.document?.page(at: 0))
        let presentedPoint = view.pdfView.convert(CGPoint(x: 400, y: 500), from: page)
        XCTAssertEqual(presentedPoint.y, 54, accuracy: 2, mode)
        XCTAssertGreaterThanOrEqual(presentedPoint.x, -1)
        XCTAssertLessThanOrEqual(presentedPoint.x, view.bounds.width + 1)
        XCTAssertEqual(try XCTUnwrap(view.getPosition()).zoom, zoom, accuracy: 0.01, mode)
        XCTAssertEqual(view.pdfView.scaleFactor, scale, accuracy: 0.01, mode)
        let snapshot = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
          view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: snapshot)
        attachment.name = "Show point with 54pt inset - \(mode)"
        attachment.lifetime = .keepAlways
        add(attachment)
      }
    }
  }

  func testHorizontalScrollOnlyChangesWhenTargetIsOutsideViewport() throws {
    try withView { view in
      zoomIn(view)
      try show(view, page: 0, point: AnnotationPoint(x: 20, y: 420), topInset: 20)
      let scroll = try XCTUnwrap(view.pdfScrollView)
      let firstX = scroll.contentOffset.x
      try show(view, page: 0, point: AnnotationPoint(x: 100, y: 380), topInset: 20)
      XCTAssertEqual(scroll.contentOffset.x, firstX, accuracy: 1)
      try show(view, page: 0, point: AnnotationPoint(x: 550, y: 380), topInset: 20)
      XCTAssertGreaterThan(scroll.contentOffset.x, firstX)
      let page = try XCTUnwrap(view.pdfView.document?.page(at: 0))
      let presented = view.pdfView.convert(CGPoint(x: 650, y: 460), from: page)
      XCTAssertLessThanOrEqual(presented.x, view.bounds.width + 1)
    }
  }

  func testPositionSurvivesJSONAndRestoresZoomAndPlaceAfterJumpInBothModes() throws {
    for mode in ["continuous", "book"] {
      try withView(mode: mode) { view in
        zoomIn(view)
        XCTAssertEqual(try XCTUnwrap(view.getPosition()).zoom, 2, accuracy: 0.01, mode)
        try show(view, page: 0, point: AnnotationPoint(x: 550, y: 450), topInset: 80)
        let saved = try XCTUnwrap(view.getPosition())
        let roundTrip = try JSONDecoder().decode(ViewPosition.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(roundTrip, saved)
        let scale = view.pdfView.scaleFactor
        var pages: [Int] = []
        view.onPageChanged.onEventSent = { if let page = $0["page"] as? Int { pages.append(page) } }
        try show(view, page: 2, point: AnnotationPoint(x: 50, y: 500), topInset: 40)
        XCTAssertEqual(pages.last, 2, mode)
        XCTAssertEqual(try XCTUnwrap(view.getPosition()).zoom, saved.zoom, accuracy: 0.01, mode)
        // Simulate changing the pinch zoom between the jump and the restoration.
        view.pdfView.scaleFactor *= 0.8
        settle()
        let restored = expectation(description: "restore position")
        view.restorePosition(roundTrip, animated: false) {
          XCTAssertTrue($0)
          restored.fulfill()
        }
        wait(for: [restored], timeout: 2)
        settle()
        let result = try XCTUnwrap(view.getPosition())
        XCTAssertEqual(result.page, saved.page, mode)
        XCTAssertEqual(result.point.x, saved.point.x, accuracy: 2, mode)
        XCTAssertEqual(result.point.y, saved.point.y, accuracy: 2, mode)
        XCTAssertEqual(result.zoom, saved.zoom, accuracy: 0.01, mode)
        XCTAssertEqual(view.pdfView.scaleFactor, scale, accuracy: 0.01, mode)
      }
    }
  }

  func testRotatedAndCroppedPageTargetUsesVisiblePageCoordinates() throws {
    for mode in ["continuous", "book"] {
      try withView(mode: mode, rotation: 90) { view in
        zoomIn(view, factor: 4)
        try show(view, page: 1, point: AnnotationPoint(x: 420, y: 300), topInset: 70)
        let page = try XCTUnwrap(view.pdfView.document?.page(at: 1))
        // The 90° rotation maps visible (420, 300) to native (400, 500).
        let presented = view.pdfView.convert(CGPoint(x: 400, y: 500), from: page)
        XCTAssertEqual(presented.y, 70, accuracy: 2, mode)
      }
    }
  }

  func testContinuousPositionNearDocumentEndClampsToLastPageBottom() throws {
    try withView { view in
      try show(view, page: 2, point: AnnotationPoint(x: 300, y: 5), topInset: 0)
      let page = try XCTUnwrap(view.pdfView.document?.page(at: 2))
      let presented = view.pdfView.convert(CGPoint(x: 400, y: 85), from: page)
      XCTAssertGreaterThan(presented.y, 0)
      XCTAssertEqual(presented.y, view.bounds.height, accuracy: 12)
    }
  }

  func testPositionCanReferToMarginOutsideFittedPage() throws {
    try withView(mode: "book", rotation: 90) { view in
      let saved = try XCTUnwrap(view.getPosition())
      XCTAssertEqual(saved.zoom, 1, accuracy: 0.01)
      XCTAssertGreaterThan(saved.point.y, 600)
      try show(view, page: 2, point: AnnotationPoint(x: 420, y: 300), topInset: 0)
      let restored = expectation(description: "restore fitted margin")
      view.restorePosition(saved, animated: false) {
        XCTAssertTrue($0)
        restored.fulfill()
      }
      wait(for: [restored], timeout: 2)
      settle()
      let result = try XCTUnwrap(view.getPosition())
      XCTAssertEqual(result.page, saved.page)
      XCTAssertEqual(result.point.x, saved.point.x, accuracy: 2)
      XCTAssertEqual(result.point.y, saved.point.y, accuracy: 2)
    }
  }

  func testRestorationUsesCurrentFitAfterResizeAndModeChange() throws {
    try withView { view in
      zoomIn(view)
      try show(view, page: 1, point: AnnotationPoint(x: 500, y: 420), topInset: 40)
      let saved = try XCTUnwrap(view.getPosition())
      view.setDisplayMode("book")
      view.frame = CGRect(x: 0, y: 0, width: 440, height: 320)
      view.layoutIfNeeded()
      settle()
      let restored = expectation(description: "restore resized book")
      view.restorePosition(saved, animated: false) {
        XCTAssertTrue($0)
        restored.fulfill()
      }
      wait(for: [restored], timeout: 2)
      settle()
      let result = try XCTUnwrap(view.getPosition())
      XCTAssertEqual(result.page, saved.page)
      XCTAssertEqual(result.zoom, saved.zoom, accuracy: 0.01)
      let page = try XCTUnwrap(view.pdfView.document?.page(at: saved.page))
      let rect = view.pdfView.convert(page.bounds(for: .cropBox), from: page)
      let savedNative = CGPoint(x: saved.point.x + 100, y: saved.point.y + 80)
      let presented = view.pdfView.convert(savedNative, from: page)
      // With the new layout, a page may be centred or the saved spot may clamp to an edge.
      XCTAssertEqual(presented.x, nearestLanding(within: view.bounds.width, pageExtent: rect.width,
                                                 originalPoint: presented.x - rect.minX), accuracy: 2)
      XCTAssertEqual(presented.y, nearestLanding(within: view.bounds.height, pageExtent: rect.height,
                                                 originalPoint: presented.y - rect.minY), accuracy: 2)
    }
  }

  func testMissingPageReturnsFalseAndDoesNotMove() throws {
    try withView { view in
      let saved = try XCTUnwrap(view.getPosition())
      var outcomes: [Bool] = []
      view.showPoint(page: 3, point: saved.point, topInset: 0, animated: false) { outcomes.append($0) }
      view.restorePosition(ViewPosition(page: -1, point: saved.point, zoom: 2), animated: false) { outcomes.append($0) }
      XCTAssertEqual(outcomes, [false, false])
      XCTAssertEqual(view.getPosition(), saved)
    }
  }

  func testInterruptedAnimatedMoveCompletesFalseAndSubsequentMoveArrives() throws {
    try XCTSkipIf(UIAccessibility.isReduceMotionEnabled)
    try withView { view in
      let interrupted = expectation(description: "interrupted")
      view.showPoint(page: 2, point: AnnotationPoint(x: 300, y: 420), topInset: 60, animated: true) {
        XCTAssertFalse($0)
        interrupted.fulfill()
      }
      view.goToPage(0)
      wait(for: [interrupted], timeout: 2)
      let arrived = expectation(description: "arrived")
      view.showPoint(page: 1, point: AnnotationPoint(x: 300, y: 420), topInset: 60, animated: true) {
        XCTAssertTrue($0)
        arrived.fulfill()
      }
      wait(for: [arrived], timeout: 2)
      let page = try XCTUnwrap(view.pdfView.document?.page(at: 1))
      XCTAssertEqual(view.pdfView.convert(CGPoint(x: 400, y: 500), from: page).y, 60, accuracy: 2)
    }
  }

  func testBookPageJumpAtFitCanBeInterruptedWhileSliding() throws {
    try XCTSkipIf(UIAccessibility.isReduceMotionEnabled)
    try withView(mode: "book") { view in
      let interrupted = expectation(description: "interrupted book jump")
      view.showPoint(page: 2, point: AnnotationPoint(x: 300, y: 420), topInset: 0, animated: true) {
        XCTAssertFalse($0)
        interrupted.fulfill()
      }
      view.goToPage(0)
      wait(for: [interrupted], timeout: 2)
      XCTAssertEqual(view.pdfView.transform, .identity)
      XCTAssertEqual(view.getPosition()?.page, 0)
    }
  }

  private func nearestLanding(within viewport: CGFloat, pageExtent: CGFloat, originalPoint: CGFloat) -> CGFloat {
    if pageExtent < viewport { return originalPoint + (viewport - pageExtent) / 2 }
    return originalPoint - min(max(originalPoint, 0), pageExtent - viewport)
  }

  private func withView(
    mode: String = "continuous", rotation: Int = 0, test: (ExpoPdfMarkupView) throws -> Void
  ) throws {
    let media = CGRect(x: 0, y: 0, width: 800, height: 1000)
    let data = UIGraphicsPDFRenderer(bounds: media).pdfData { context in
      for _ in 0 ..< 3 {
        context.beginPage()
        UIColor.white.setFill()
        context.fill(media)
        UIColor.blue.setFill()
        context.fill(CGRect(x: 394, y: 494, width: 12, height: 12))
      }
    }
    let document = try XCTUnwrap(PDFDocument(data: data))
    for index in 0 ..< document.pageCount {
      let page = try XCTUnwrap(document.page(at: index))
      page.setBounds(CGRect(x: 100, y: 80, width: 600, height: 840), for: .cropBox)
      page.rotation = rotation
    }
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
    let controller = UIViewController()
    window.rootViewController = controller
    window.makeKeyAndVisible()
    let view = ExpoPdfMarkupView(appContext: nil)
    view.frame = CGRect(x: 0, y: 0, width: 320, height: 440)
    controller.view.addSubview(view)
    view.layoutIfNeeded()
    view.setDisplayMode(mode)
    view.pdfView.document = document
    view.pdfView.layoutDocumentView()
    settle()
    defer { window.isHidden = true }
    try test(view)
  }

  private func zoomIn(_ view: ExpoPdfMarkupView, factor: CGFloat = 2) {
    view.pdfView.scaleFactor *= factor
    settle()
  }

  private func settle() {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
  }

  private func show(_ view: ExpoPdfMarkupView, page: Int, point: AnnotationPoint, topInset: CGFloat) throws {
    let arrived = expectation(description: "show point")
    view.showPoint(page: page, point: point, topInset: topInset, animated: false) {
      XCTAssertTrue($0)
      arrived.fulfill()
    }
    wait(for: [arrived], timeout: 2)
    settle()
  }
}
