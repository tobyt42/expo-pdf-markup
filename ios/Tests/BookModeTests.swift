@testable internal import ExpoPdfMarkup
import PDFKit
import XCTest

final class BookModeTests: XCTestCase {
  var view: ExpoPdfMarkupView!
  var reportedPages: [Int] = []

  override func setUp() {
    super.setUp()
    view = ExpoPdfMarkupView(appContext: nil)
    view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
    view.layoutIfNeeded()
    reportedPages = []
    view.onPageChanged.onEventSent = { [weak self] payload in
      if let page = payload["page"] as? Int {
        self?.reportedPages.append(page)
      }
    }
  }

  override func tearDown() {
    view = nil
    super.tearDown()
  }

  private func fixturePath(_ name: String) throws -> String {
    let url = Bundle(for: type(of: self)).url(forResource: name, withExtension: "pdf")
    return try XCTUnwrap(url, "\(name).pdf missing from test bundle").path
  }

  private func loadBook(_ name: String = "book-sample", startPage: Int = 0) throws {
    view.setDisplayMode("book")
    try view.loadPdf(from: fixturePath(name))
    view.layoutIfNeeded()
    view.goToPage(startPage)
    reportedPages = []
  }

  private var shownPage: Int? {
    guard let document = view.pdfView.document, let page = view.pdfView.currentPage else { return nil }
    return document.index(for: page)
  }

  // MARK: - Presentation

  func testBookModeShowsOnePageAtATime() throws {
    try loadBook()
    XCTAssertEqual(view.pdfView.displayMode, .singlePage)
    XCTAssertTrue(view.pdfView.autoScales)
  }

  func testSwitchingModesKeepsTheCurrentPage() throws {
    try view.loadPdf(from: fixturePath("book-sample"))
    view.layoutIfNeeded()
    view.goToPage(3)
    reportedPages = []

    view.setDisplayMode("book")
    XCTAssertEqual(shownPage, 3)
    XCTAssertEqual(reportedPages, [], "switching mode is not a turn")

    view.setDisplayMode("continuous")
    XCTAssertEqual(shownPage, 3)
    XCTAssertEqual(view.pdfView.displayMode, .singlePageContinuous)
  }

  func testContinuousModeIsLeftAsItWas() throws {
    let gesturesBefore = view.pdfView.gestureRecognizers?.count ?? 0
    view.setDisplayMode("book")
    view.setDisplayMode("continuous")
    try view.loadPdf(from: fixturePath("book-sample"))

    XCTAssertEqual(view.pdfView.displayMode, .singlePageContinuous)
    XCTAssertEqual(view.pdfView.displayDirection, .vertical)
    XCTAssertEqual(view.pdfView.pageBreakMargins, UIEdgeInsets(top: 0, left: 0, bottom: 8, right: 0))
    XCTAssertEqual(view.pdfView.gestureRecognizers?.count ?? 0, gesturesBefore)
  }

  func testRotatingOrResizingKeepsTheCurrentPage() throws {
    try loadBook(startPage: 3)
    view.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
    view.layoutIfNeeded()
    XCTAssertEqual(shownPage, 3)
    XCTAssertEqual(view.pdfView.frame, view.bounds)
    XCTAssertEqual(reportedPages, [])
  }

  func testDisplayModeSetBeforeTheSourceStillAppliesBookMode() throws {
    try loadBook()
    XCTAssertEqual(shownPage, 0)
    XCTAssertEqual(view.pdfView.displayMode, .singlePage)
  }

  // MARK: - Edge taps

  func testTappingTheRightEdgeTurnsToTheNextPage() throws {
    try loadBook(startPage: 2)
    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    XCTAssertEqual(shownPage, 3)
    XCTAssertEqual(reportedPages, [3])
  }

  func testTappingTheLeftEdgeTurnsToThePreviousPage() throws {
    try loadBook(startPage: 2)
    view.handleBookTap(at: CGPoint(x: 5, y: 300))
    XCTAssertEqual(shownPage, 1)
    XCTAssertEqual(reportedPages, [1])
  }

  func testEdgeZonesAreTheOuterQuarter() throws {
    try loadBook(startPage: 2)
    view.handleBookTap(at: CGPoint(x: 101, y: 300))
    view.handleBookTap(at: CGPoint(x: 200, y: 300))
    view.handleBookTap(at: CGPoint(x: 299, y: 300))
    XCTAssertEqual(shownPage, 2, "a tap in the middle does nothing")
    XCTAssertEqual(reportedPages, [])

    view.handleBookTap(at: CGPoint(x: 99, y: 300))
    XCTAssertEqual(shownPage, 1)
  }

  func testEdgeZonesAreAtLeast44PointsWide() throws {
    view.frame = CGRect(x: 0, y: 0, width: 120, height: 400)
    view.layoutIfNeeded()
    try loadBook(startPage: 2)

    view.handleBookTap(at: CGPoint(x: 42, y: 200))
    XCTAssertEqual(shownPage, 1)
    view.handleBookTap(at: CGPoint(x: 78, y: 200))
    XCTAssertEqual(shownPage, 2)
    view.handleBookTap(at: CGPoint(x: 60, y: 200))
    XCTAssertEqual(shownPage, 2)
  }

  func testTheSecondTapOfADoubleTapOnAnEdgeDoesNotTurnAgain() throws {
    try loadBook(startPage: 2)
    view.handleBookTap(at: CGPoint(x: 395, y: 300), tapCount: 1)
    view.handleBookTap(at: CGPoint(x: 395, y: 300), tapCount: 2)
    XCTAssertEqual(shownPage, 3, "a double-tap on an edge turns once")
    view.handleBookTap(at: CGPoint(x: 395, y: 300), tapCount: 3)
    XCTAssertEqual(shownPage, 4, "a third quick tap starts a new pair, as on Android")
    XCTAssertEqual(reportedPages, [3, 4])
  }

  func testDoubleTapZoomsOnlyInTheMiddleRegion() throws {
    try loadBook(startPage: 2)
    XCTAssertNotNil(view.bookEdgeTurn(at: CGPoint(x: 395, y: 300)), "an edge double-tap is held back from zooming")
    XCTAssertNotNil(view.bookEdgeTurn(at: CGPoint(x: 5, y: 300)))
    XCTAssertNil(view.bookEdgeTurn(at: CGPoint(x: 200, y: 300)), "a double-tap in the middle zooms")

    view.pdfView.scaleFactor = view.pdfView.scaleFactorForSizeToFit * 2
    XCTAssertNil(view.bookEdgeTurn(at: CGPoint(x: 395, y: 300)), "zoomed in, edges don't turn, so double-tap zooms out")
  }

  @MainActor func testPDFKitDoubleTapZoomWaitsForTheEdgeDoubleTap() throws {
    let window = try hostInWindow()
    try loadBook()
    let edgeDoubleTap = try XCTUnwrap(view.bookEdgeDoubleTapGesture)
    XCTAssertEqual(edgeDoubleTap.numberOfTapsRequired, 2)
    let pdfKitDoubleTap = try XCTUnwrap(
      view.pdfView.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }
        .first { $0 !== edgeDoubleTap && $0.numberOfTapsRequired == 2 },
      "PDFView has its own double-tap zoom"
    )
    let delegate = try XCTUnwrap(edgeDoubleTap.delegate)
    XCTAssertEqual(
      delegate.gestureRecognizer?(edgeDoubleTap, shouldBeRequiredToFailBy: pdfKitDoubleTap),
      true
    )
    XCTAssertNotEqual(
      try delegate.gestureRecognizer?(edgeDoubleTap, shouldBeRequiredToFailBy: XCTUnwrap(view.bookTapGesture)),
      true,
      "single edge taps still turn straight away"
    )

    view.edgeTapsTurnPages = false
    XCTAssertFalse(edgeDoubleTap.isEnabled)
    XCTAssertEqual(delegate.gestureRecognizer?(edgeDoubleTap, shouldBeRequiredToFailBy: pdfKitDoubleTap), false)
    view.edgeTapsTurnPages = true
    XCTAssertTrue(edgeDoubleTap.isEnabled)
    XCTAssertEqual(delegate.gestureRecognizer?(edgeDoubleTap, shouldBeRequiredToFailBy: pdfKitDoubleTap), true)

    view.setDisplayMode("continuous")
    XCTAssertNil(view.bookEdgeDoubleTapGesture)
    window.isHidden = true
  }

  func testEdgeTapsDoNothingInContinuousMode() throws {
    try view.loadPdf(from: fixturePath("book-sample"))
    view.layoutIfNeeded()
    view.goToPage(2)
    reportedPages = []

    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    XCTAssertEqual(shownPage, 2)
    XCTAssertEqual(reportedPages, [])
  }

  // MARK: - Swipes

  func testSwipingLeftTurnsToTheNextPage() throws {
    try loadBook(startPage: 2)
    view.endBookSwipe(translationX: -150, velocityX: -300)
    XCTAssertEqual(shownPage, 3)
    XCTAssertEqual(reportedPages, [3])
  }

  func testSwipingRightTurnsToThePreviousPage() throws {
    try loadBook(startPage: 2)
    view.endBookSwipe(translationX: 150, velocityX: 300)
    XCTAssertEqual(shownPage, 1)
    XCTAssertEqual(reportedPages, [1])
  }

  func testAFastFlickTurnsEvenOverAShortDistance() throws {
    try loadBook(startPage: 2)
    view.endBookSwipe(translationX: -30, velocityX: -900)
    XCTAssertEqual(shownPage, 3)
  }

  func testAShortSlowDragSpringsBackWithoutTurning() throws {
    try loadBook(startPage: 2)
    view.endBookSwipe(translationX: -30, velocityX: -50)
    XCTAssertEqual(shownPage, 2)
    XCTAssertEqual(reportedPages, [])
  }

  func testSwipeLeftMeansNextInARightToLeftLayout() throws {
    view.semanticContentAttribute = .forceRightToLeft
    view.pdfView.semanticContentAttribute = .forceRightToLeft
    try loadBook(startPage: 2)
    view.endBookSwipe(translationX: -150, velocityX: -300)
    XCTAssertEqual(shownPage, 3)
  }

  func testSwipesDoNotTurnWithAMarkupToolActive() throws {
    try loadBook(startPage: 2)
    view.setAnnotationMode("ink")
    view.endBookSwipe(translationX: -150, velocityX: -300)
    XCTAssertEqual(shownPage, 2)
    XCTAssertEqual(reportedPages, [])
  }

  func testSwipesDoNotTurnWhileZoomedIn() throws {
    try loadBook(startPage: 2)
    view.pdfView.scaleFactor = view.pdfView.scaleFactorForSizeToFit * 2
    view.endBookSwipe(translationX: -150, velocityX: -300)
    XCTAssertEqual(shownPage, 2)
    XCTAssertEqual(reportedPages, [])
  }

  func testSwipingPastTheLastPageBounces() throws {
    try loadBook(startPage: 5)
    view.endBookSwipe(translationX: -150, velocityX: -300)
    XCTAssertEqual(shownPage, 5)
    XCTAssertEqual(reportedPages, [])
  }

  // MARK: - Animation on screen

  private func hostInWindow() throws -> UIWindow {
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                              "Native test host scene must exist")
    let window = UIWindow(windowScene: scene)
    window.frame = view.frame
    window.rootViewController = UIViewController()
    window.addSubview(view)
    window.isHidden = false
    view.layoutIfNeeded()
    return window
  }

  private func waitForAnimations() {
    let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      self.view.pdfView.transform == .identity &&
        (self.view.pdfView.layer.animationKeys()?.isEmpty ?? true) &&
        self.view.bookTurnSnapshot == nil
    }, object: nil)
    settled.expectationDescription = "book animations settle"
    // PDFKit and animation completions can be delayed on a busy simulator.
    wait(for: [settled], timeout: 60)
  }

  func testAnimatedTurnSlidesAndSettlesOnTheNewPage() throws {
    let window = try hostInWindow()
    try loadBook(startPage: 2)
    let subviewsBefore = view.subviews.count

    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    XCTAssertEqual(shownPage, 3)
    XCTAssertNotNil(view.pdfView.layer.animationKeys(), "the new page slides in")
    XCTAssertEqual(view.subviews.count, subviewsBefore + 1, "the outgoing page slides out")

    waitForAnimations()
    XCTAssertEqual(view.pdfView.transform, .identity)
    XCTAssertEqual(view.subviews.count, subviewsBefore, "the outgoing snapshot is removed")
    XCTAssertEqual(reportedPages, [3])
    window.isHidden = true
  }

  func testAnimatedBounceReturnsToRest() throws {
    let window = try hostInWindow()
    try loadBook(startPage: 5)
    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    waitForAnimations()
    XCTAssertEqual(view.pdfView.transform, .identity)
    XCTAssertEqual(shownPage, 5)
    window.isHidden = true
  }

  // MARK: - Ends of the document

  func testTurningBeforeTheFirstPageBouncesBack() throws {
    try loadBook(startPage: 0)
    view.handleBookTap(at: CGPoint(x: 5, y: 300))
    XCTAssertEqual(shownPage, 0)
    XCTAssertEqual(reportedPages, [])
  }

  func testTurningPastTheLastPageBouncesAndDoesNotWrap() throws {
    try loadBook(startPage: 5)
    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    XCTAssertEqual(shownPage, 5)
    XCTAssertEqual(reportedPages, [])
  }

  func testAOnePageDocumentNeverTurns() throws {
    try loadBook("single-page")
    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    view.handleBookTap(at: CGPoint(x: 5, y: 300))
    XCTAssertEqual(shownPage, 0)
    XCTAssertEqual(reportedPages, [])
  }

  // MARK: - page prop and onPageChanged

  func testPagePropJumpsInBookMode() throws {
    try loadBook(startPage: 0)
    view.goToPage(4)
    XCTAssertEqual(shownPage, 4)
    XCTAssertEqual(reportedPages, [4])
  }

  func testPagePropResetsTheNewPageToFit() throws {
    try loadBook(startPage: 2)
    view.pdfView.scaleFactor = view.pdfView.scaleFactorForSizeToFit * 2
    view.goToPage(4)
    XCTAssertEqual(shownPage, 4)
    XCTAssertEqual(view.pdfView.scaleFactor, view.pdfView.scaleFactorForSizeToFit, accuracy: 0.001)
    XCTAssertTrue(view.pdfView.autoScales)
    XCTAssertEqual(reportedPages, [4], "a jump reports the new page once")
  }

  func testOnPageChangedFiresOncePerTurn() throws {
    try loadBook(startPage: 0)
    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    view.handleBookTap(at: CGPoint(x: 5, y: 300))
    XCTAssertEqual(reportedPages, [1, 2, 1])
  }

  // MARK: - Turn policy

  func testEdgeTapsDoNotTurnWithAnyMarkupToolActive() throws {
    try loadBook(startPage: 2)
    for mode in ["ink", "highlight", "underline", "text", "stamp", "move", "eraser"] {
      view.setAnnotationMode(mode)
      view.handleBookTap(at: CGPoint(x: 395, y: 300))
      view.handleBookTap(at: CGPoint(x: 5, y: 300))
      XCTAssertEqual(shownPage, 2, "\(mode) must block edge taps")
    }
    XCTAssertEqual(reportedPages, [])

    view.setAnnotationMode("none")
    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    XCTAssertEqual(shownPage, 3)
  }

  func testInkLandsOnThePageShownInBookMode() throws {
    try loadBook(startPage: 3)
    view.setAnnotationMode("ink")
    let overlay = try XCTUnwrap(view.inkOverlayView)
    overlay.onBegan?(CGPoint(x: 150, y: 250))
    overlay.onMoved?(CGPoint(x: 200, y: 300))
    overlay.onMoved?(CGPoint(x: 250, y: 350))
    overlay.onEnded?()

    XCTAssertEqual(shownPage, 3)
    let data = try XCTUnwrap(AnnotationSerializer.deserialize(from: view.serializeCurrentAnnotations()))
    XCTAssertEqual(data.annotations.map(\.page), [3])
  }

  func testEdgeTapsDoNotTurnWhileZoomedIn() throws {
    try loadBook(startPage: 2)
    view.pdfView.scaleFactor = view.pdfView.scaleFactorForSizeToFit * 2
    view.handleBookTap(at: CGPoint(x: 395, y: 300))
    XCTAssertEqual(shownPage, 2)
    XCTAssertEqual(reportedPages, [])
  }

  func testTurningResetsTheNewPageToFit() throws {
    try loadBook(startPage: 2)
    view.pdfView.scaleFactor = view.pdfView.scaleFactorForSizeToFit * 2
    XCTAssertTrue(view.turnBookPage(.next, from: .key))
    XCTAssertEqual(shownPage, 3)
    XCTAssertEqual(view.pdfView.scaleFactor, view.pdfView.scaleFactorForSizeToFit, accuracy: 0.001)
  }

  // MARK: - Hardware keys

  private static let nextKeys = [UIKeyCommand.inputRightArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputPageDown]
  private static let previousKeys = [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputPageUp]

  /// The key command the view offers UIKit for an unmodified `input`, if any.
  private func keyCommand(_ input: String) -> UIKeyCommand? {
    view.keyCommands?.first { $0.input == input && $0.modifierFlags.isEmpty }
  }

  /// Presses `input` the way UIKit delivers a hardware key: through the view's key command.
  /// A key the view has no command for does nothing.
  private func press(_ input: String) {
    guard let command = keyCommand(input), let action = command.action else { return }
    view.perform(action, with: command)
  }

  func testRightDownAndPageDownTurnToTheNextPage() throws {
    for input in Self.nextKeys {
      try loadBook(startPage: 2)
      press(input)
      XCTAssertEqual(shownPage, 3, "\(input) goes to the next page")
      XCTAssertEqual(reportedPages, [3])
    }
  }

  func testLeftUpAndPageUpTurnToThePreviousPage() throws {
    for input in Self.previousKeys {
      try loadBook(startPage: 2)
      press(input)
      XCTAssertEqual(shownPage, 1, "\(input) goes to the previous page")
      XCTAssertEqual(reportedPages, [1])
    }
  }

  func testArrowKeysTakePriorityOverSystemScrolling() throws {
    try loadBook()
    for input in Self.nextKeys + Self.previousKeys {
      XCTAssertEqual(keyCommand(input)?.wantsPriorityOverSystemBehavior, true, input)
    }
  }

  func testSpaceIsNotMapped() throws {
    try loadBook(startPage: 2)
    XCTAssertNil(keyCommand(" "))
    press(" ")
    XCTAssertEqual(shownPage, 2)
    XCTAssertEqual(reportedPages, [])
  }

  func testContinuousModeRespondsToNoKeys() throws {
    try view.loadPdf(from: fixturePath("book-sample"))
    view.layoutIfNeeded()
    view.goToPage(2)
    reportedPages = []

    XCTAssertTrue(view.keyCommands?.isEmpty ?? true)
    XCTAssertFalse(view.canBecomeFirstResponder)
    for input in Self.nextKeys + Self.previousKeys {
      press(input)
    }
    XCTAssertEqual(reportedPages, [])
  }

  func testKeysTurnWhileZoomedInAndWithAMarkupToolActive() throws {
    try loadBook(startPage: 2)
    view.setAnnotationMode("ink")
    view.pdfView.scaleFactor = view.pdfView.scaleFactorForSizeToFit * 2

    press(UIKeyCommand.inputPageDown)
    XCTAssertEqual(shownPage, 3)
    for mode in ["highlight", "underline", "text", "stamp", "move", "eraser"] {
      view.setAnnotationMode(mode)
      press(UIKeyCommand.inputLeftArrow)
    }
    XCTAssertEqual(reportedPages, [3, 2, 1, 0])
  }

  func testKeyTurnsBounceAtBothEndsAndReportOncePerTurn() throws {
    try loadBook(startPage: 0)
    press(UIKeyCommand.inputLeftArrow)
    XCTAssertEqual(shownPage, 0)
    XCTAssertEqual(reportedPages, [])

    for _ in 0 ..< 8 {
      press(UIKeyCommand.inputPageDown)
    }
    XCTAssertEqual(shownPage, 5)
    XCTAssertEqual(reportedPages, [1, 2, 3, 4, 5], "no wrap past the last page")
  }

  /// The responder UIKit asks first for an unmodified `input`: the nearest one up the responder
  /// chain from the first responder that has a key command for it.
  @MainActor private func responderAnswering(_ input: String) -> UIResponder? {
    var responder = UIResponder.currentFirstResponder
    while let current = responder {
      if current.keyCommands?.contains(where: { $0.input == input && $0.modifierFlags.isEmpty }) == true {
        return current
      }
      responder = current.next
    }
    return nil
  }

  @MainActor func testBookModeTakesKeyFocusOnScreen() throws {
    let window = try hostInWindow()
    window.makeKey()
    try loadBook()
    // PDFKit's own views may hold first responder, but none of them claims these keys.
    for input in Self.nextKeys + Self.previousKeys {
      XCTAssertTrue(responderAnswering(input) === view, "\(input) reaches the view with no help from the host app")
    }

    view.setDisplayMode("continuous")
    XCTAssertFalse(responderAnswering(UIKeyCommand.inputRightArrow) === view)
    window.isHidden = true
  }

  func testKeysAreIgnoredWhileATextInputHasFocus() throws {
    let window = try hostInWindow()
    window.makeKey()
    try loadBook(startPage: 2)
    let field = UITextField(frame: CGRect(x: 0, y: 0, width: 100, height: 30))
    window.addSubview(field)
    XCTAssertTrue(field.becomeFirstResponder())

    view.setDisplayMode("continuous")
    view.setDisplayMode("book")
    XCTAssertTrue(field.isFirstResponder, "book mode never takes focus from a text input")
    for input in Self.nextKeys + Self.previousKeys {
      press(input)
    }
    XCTAssertEqual(shownPage, 2)
    XCTAssertEqual(reportedPages, [])

    field.resignFirstResponder()
    press(UIKeyCommand.inputRightArrow)
    XCTAssertEqual(reportedPages, [3])
    window.isHidden = true
  }
}
