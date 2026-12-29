import ExpoModulesCore
import PDFKit

class ExpoPdfMarkupView: ExpoView, UIGestureRecognizerDelegate {
  let pdfView = PDFView()
  let onPageChanged = EventDispatcher()
  let onLoadComplete = EventDispatcher()
  let onError = EventDispatcher()
  let onAnnotationsChanged = EventDispatcher()
  let onTextInputRequested = EventDispatcher()
  var positionMove: PositionMove?
  var positionFits: [PositionFitLayout: CGFloat] = [:]
  private let positionTouchObserver = UITapGestureRecognizer(target: nil, action: nil)

  /// Draws ink in tiles above each page (see `InkPDFAnnotation`). Held here because
  /// `PDFView.pageOverlayViewProvider` is weak. Typed `AnyObject` because a stored property
  /// can't be marked `@available(iOS 16.0, *)` while the deployment target is iOS 15; it only
  /// ever holds an `InkOverlayProvider`.
  private var inkOverlayProvider: AnyObject?
  private let readOnlyLayer = ReadOnlyAnnotationLayer()
  private var currentSource: String?
  /// The annotation set last loaded or sent in `onAnnotationsChanged`, used to skip reloading
  /// the view's own write. Read-only outside the view (tests read it) so that only loading and
  /// emitting can change it.
  private(set) var currentAnnotationsJSON: String?
  private(set) var currentMode: String = "none"
  var annotationColor: String = "#FF0000" {
    didSet {
      inkShapeLayer?.strokeColor = (AnnotationSerializer.colorFromHex(annotationColor) ?? .red).cgColor
    }
  }

  var annotationLineWidth: CGFloat = 2.0
  var annotationFontFamily: String?
  var useJsTextDialog: Bool = false
  /// How ink points are written from the next edit on; changing it writes nothing.
  var inkPointFormat: InkPointFormat = .object
  var stampText: String?
  var stampSize: CGFloat = 48.0

  var inkOverlayView: InkOverlayView?
  var disabledPdfGestures: [UIGestureRecognizer] = []
  var inkShapeLayer: CAShapeLayer?
  var inkPoints: [CGPoint] = []
  private var eraserTapGesture: UITapGestureRecognizer?
  var movePanGesture: UIPanGestureRecognizer?
  var editingOverlayLayer: CAShapeLayer?
  var textTapGesture: UITapGestureRecognizer?
  var stampTapGesture: UITapGestureRecognizer?
  var bookTapGesture: UITapGestureRecognizer?
  var bookPanGesture: UIPanGestureRecognizer?
  var bookEdgeDoubleTapGesture: UITapGestureRecognizer?
  /// Tap count of the touch the book tap last received, so the second tap of a double-tap is skipped.
  var bookTapCount = 1
  var bookTurnSnapshot: UIView?
  var bookGestureDelegate: BookGestureDelegate?
  var markupOverlayView: InkOverlayView?
  var markupPreviewLayer: CAShapeLayer?
  var markupPage: PDFPage?
  var markupStartPoint: CGPoint?
  var markupEndPoint: CGPoint?
  var markupDisabledGestures: [UIGestureRecognizer] = []
  var markupScrollWasEnabled: Bool?
  var movingPage: PDFPage?
  var movingOriginalModel: AnnotationModel?
  var movingPreviewModel: AnnotationModel?
  var movingPreviewAnnotation: PDFAnnotation?
  var moveStartPoint: CGPoint?

  var pendingTextPage: PDFPage?
  var pendingTextPoint: CGPoint?
  var pendingTextAnnotation: PDFAnnotation?

  var pdfScrollView: UIScrollView? {
    pdfView.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView
  }

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    clipsToBounds = true

    pdfView.autoScales = true
    pdfView.displayMode = .singlePageContinuous
    pdfView.displayDirection = .vertical
    pdfView.pageBreakMargins = UIEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
    pdfView.backgroundColor = UIColor(white: 0.92, alpha: 1)

    if #available(iOS 16.0, *) {
      let provider = InkOverlayProvider(readOnlyLayer: readOnlyLayer)
      pdfView.pageOverlayViewProvider = provider
      inkOverlayProvider = provider
    }
    addSubview(pdfView)
    positionTouchObserver.delegate = self
    positionTouchObserver.cancelsTouchesInView = false
    addGestureRecognizer(positionTouchObserver)

    if let scrollView = pdfView.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView {
      scrollView.contentInsetAdjustmentBehavior = .never
    }

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handlePageChanged),
      name: .PDFViewPageChanged,
      object: pdfView
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handlePositionScaleChanged),
      name: .PDFViewScaleChanged,
      object: pdfView
    )
    // When a text input anywhere lets go of the keyboard, book mode takes the keys back.
    for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
      NotificationCenter.default.addObserver(self, selector: #selector(handleTextEditingEnded), name: name, object: nil)
    }
  }

  deinit {
    cancelPositionMove()
    NotificationCenter.default.removeObserver(self)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if pdfView.bounds.size != bounds.size {
      cancelPositionMove()
      positionFits.removeAll()
    }
    // Bounds and centre rather than frame: book mode slides pdfView with a transform.
    pdfView.bounds = CGRect(origin: .zero, size: bounds.size)
    pdfView.center = CGPoint(x: bounds.midX, y: bounds.midY)
    rememberPositionFit()
    inkShapeLayer?.frame = bounds
    editingOverlayLayer?.frame = pdfView.documentView?.bounds ?? .zero
    updateEditingOverlay()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil { cancelPositionMove() }
    claimBookKeyFocus()
  }

  // MARK: - Hardware keys (book mode only, see ExpoPdfMarkupView+Book.swift)

  override var canBecomeFirstResponder: Bool {
    isBookMode
  }

  override var keyCommands: [UIKeyCommand]? {
    isBookMode ? bookKeyCommands : nil
  }

  // MARK: - Props

  func setBackgroundColor(_ color: UIColor?) {
    pdfView.backgroundColor = color ?? UIColor(white: 0.92, alpha: 1)
  }

  func loadPdf(from source: String) {
    guard source != currentSource else { return }
    cancelPositionMove()
    positionFits.removeAll()
    cancelAreaMarkup()
    currentSource = source

    let fileURL = URL(fileURLWithPath: source)
    guard let document = PDFDocument(url: fileURL) else {
      onError(["message": "Failed to load PDF from: \(source)"])
      return
    }

    pdfView.document = document
    rememberPositionFit()
    refreshReadOnlyAnnotations()
    let pageCount = document.pageCount
    onLoadComplete(["pageCount": pageCount])

    // Re-apply annotations if we have them
    if let json = currentAnnotationsJSON {
      currentAnnotationsJSON = nil
      loadAnnotations(from: json)
    } else {
      updateEditingOverlay()
    }
  }

  func goToPage(_ pageIndex: Int) {
    cancelPositionMove()
    guard let document = pdfView.document else { return }
    guard pageIndex >= 0, pageIndex < document.pageCount else { return }
    guard let page = document.page(at: pageIndex) else { return }

    if let currentPage = pdfView.currentPage, document.index(for: currentPage) == pageIndex {
      return
    }

    cancelAreaMarkup()
    if isBookMode {
      jumpToBookPage(page)
    } else {
      pdfView.go(to: page)
    }
  }

  // MARK: - Annotation management

  func loadAnnotations(from json: String?) {
    guard let json, !json.isEmpty else {
      clearModuleManagedAnnotations()
      currentAnnotationsJSON = nil
      updateEditingOverlay()
      return
    }

    guard json != currentAnnotationsJSON else { return }
    currentAnnotationsJSON = json

    guard let document = pdfView.document else { return }

    clearModuleManagedAnnotations()

    guard let data = AnnotationSerializer.deserialize(from: json) else { return }

    for model in data.annotations {
      guard model.page >= 0, model.page < document.pageCount else { continue }
      guard let page = document.page(at: model.page) else { continue }
      let pageBounds = page.bounds(for: pdfView.displayBox)
      guard let pdfAnnotation = AnnotationSerializer.toPDFAnnotation(
        model,
        pageBounds: pageBounds,
        pageRotation: page.rotation
      ) else {
        continue
      }
      page.addAnnotation(pdfAnnotation)
    }

    refreshInkOverlays()
    updateEditingOverlay()
  }

  func loadReadOnlyAnnotations(from json: String?) {
    if readOnlyLayer.load(json) { refreshReadOnlyAnnotations() }
  }

  func setReadOnlyAnnotationsOpacity(_ opacity: CGFloat) {
    if readOnlyLayer.setOpacity(opacity) { refreshReadOnlyAnnotations() }
  }

  func refreshReadOnlyOverlayPreviews() {
    if !readOnlyLayer.annotationsByPage.isEmpty { refreshInkOverlays() }
  }

  private func refreshReadOnlyAnnotations() {
    if #available(iOS 16.0, *) {
      refreshInkOverlays()
    } else if let document = pdfView.document {
      readOnlyLayer.applyNative(to: document)
    }
  }

  /// Redraws the ink overlays from the pages' current annotations. Overlays also follow ink
  /// joining or leaving a page on their own; this covers the module's own edits at once.
  func refreshInkOverlays() {
    if #available(iOS 16.0, *) {
      (inkOverlayProvider as? InkOverlayProvider)?.reloadAll()
    }
  }

  func serializeCurrentAnnotations() -> String {
    guard let document = pdfView.document else {
      return "{\"version\":1,\"annotations\":[]}"
    }

    var models: [AnnotationModel] = []
    for pageIndex in 0 ..< document.pageCount {
      guard let page = document.page(at: pageIndex) else { continue }
      for annotation in page.annotations {
        if let model = AnnotationSerializer.toModel(from: annotation, page: pageIndex) {
          models.append(model)
        }
      }
    }

    let data = AnnotationsData(version: 1, annotations: models)
    return AnnotationSerializer.serialize(data, inkPointFormat: inkPointFormat)
      ?? "{\"version\":1,\"annotations\":[]}"
  }

  func emitAnnotationsChanged() {
    let json = serializeCurrentAnnotations()
    currentAnnotationsJSON = json
    onAnnotationsChanged(["annotations": json])
    refreshInkOverlays()
    updateEditingOverlay()
  }

  private func clearModuleManagedAnnotations() {
    guard let document = pdfView.document else { return }
    for pageIndex in 0 ..< document.pageCount {
      guard let page = document.page(at: pageIndex) else { continue }
      let toRemove = page.annotations.filter { AnnotationSerializer.isModuleManaged($0) }
      for annotation in toRemove {
        page.removeAnnotation(annotation)
      }
    }
    refreshInkOverlays()
    updateEditingOverlay()
  }

  // MARK: - Display mode

  /// `"continuous"` (default) or `"book"`. See `ExpoPdfMarkupView+Book.swift`.
  private(set) var displayMode: String = "continuous"

  func setDisplayMode(_ mode: String) {
    let normalised = mode == "book" ? "book" : "continuous"
    guard normalised != displayMode else { return }
    cancelPositionMove()
    positionFits.removeAll()
    cancelAreaMarkup()
    displayMode = normalised
    applyDisplayMode()
  }

  // MARK: - Annotation mode

  func setAnnotationMode(_ mode: String) {
    let previousMode = currentMode
    currentMode = mode

    // Clean up previous mode
    if previousMode != mode {
      switch previousMode {
      case "ink": removeInkMode()
      case "eraser": removeEraserGesture()
      case "move": removeMoveMode()
      case "text": removeTextGesture()
      case "stamp": removeStampGesture()
      case "highlight", "underline": removeAreaMarkupMode()
      default: break
      }
    }

    switch mode {
    case "ink":
      setupInkMode()
    case "eraser":
      setupEraserGesture()
    case "move":
      setupMoveMode()
    case "highlight", "underline":
      setupAreaMarkupMode()
    case "text":
      setupTextGesture()
    case "stamp":
      setupStampGesture()
    default:
      break
    }

    updateEditingOverlay()
  }

  // MARK: - Eraser

  private func setupEraserGesture() {
    guard eraserTapGesture == nil else { return }
    let tap = UITapGestureRecognizer(target: self, action: #selector(handleEraserTap(_:)))
    tap.delegate = self
    pdfView.addGestureRecognizer(tap)
    eraserTapGesture = tap
  }

  private func removeEraserGesture() {
    if let gesture = eraserTapGesture {
      pdfView.removeGestureRecognizer(gesture)
      eraserTapGesture = nil
    }
  }

  @objc func handleEraserTap(_ gesture: UITapGestureRecognizer) {
    let location = gesture.location(in: pdfView)
    guard let page = pdfView.page(for: location, nearest: true) else { return }

    let pdfPoint = pdfView.convert(location, to: page)

    // Use path-based hit testing — page.annotation(at:) only checks bounds rect,
    // which is the full page for our ink annotations. Instead, test each annotation's
    // actual path with a stroke tolerance.
    if let annotation = hitTestAnnotation(at: pdfPoint, on: page) {
      page.removeAnnotation(annotation)
      emitAnnotationsChanged()
    }
  }

  func hitTestAnnotation(at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
    for annotation in page.annotations.reversed() {
      guard AnnotationSerializer.isModuleManaged(annotation) else { continue }

      if let paths = annotation.paths {
        let tolerance = max(annotation.border?.lineWidth ?? 2.0, 10.0)
        for path in paths {
          let hitPath = path.cgPath.copy(
            strokingWithWidth: tolerance,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 0
          )
          let localPoint = CGPoint(x: point.x - annotation.bounds.minX, y: point.y - annotation.bounds.minY)
          if hitPath.contains(localPoint) {
            return annotation
          }
        }
      } else if ((annotation as? AreaUnderlinePDFAnnotation)?.renderedBounds ?? (annotation as? StampPDFAnnotation)?
        .contentBounds ?? annotation.bounds).contains(point) {
        return annotation
      }
    }
    return nil
  }

  // MARK: - UIGestureRecognizerDelegate

  func gestureRecognizer(
    _: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
  ) -> Bool {
    true
  }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive _: UITouch) -> Bool {
    if gestureRecognizer === positionTouchObserver {
      cancelPositionMove()
      return false
    }
    return true
  }

  // MARK: - Page change notification

  @objc private func handlePositionScaleChanged() {
    rememberPositionFit()
  }

  @objc private func handlePageChanged() {
    rememberPositionFit()
    cancelAreaMarkup()
    guard let document = pdfView.document,
          let currentPage = pdfView.currentPage else { return }

    let pageIndex = document.index(for: currentPage)
    let pageCount = document.pageCount
    let bounds = currentPage.bounds(for: pdfView.displayBox)
    onPageChanged([
      "page": pageIndex,
      "pageCount": pageCount,
      "pageWidth": bounds.width,
      "pageHeight": bounds.height,
    ])
    updateEditingOverlay()
  }
}
