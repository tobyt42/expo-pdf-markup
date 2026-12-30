import PDFKit
import UIKit.UIGestureRecognizerSubclass

extension ExpoPdfMarkupView {
  func loadMarkers(from json: String?) {
    guard markerLayer != nil || (json != nil && json != "") else { return }
    let markers = markerLayer ?? MarkerLayer(view: self)
    markerLayer = markers
    markers.load(json)
  }

  func pulseMarker(_ id: String) {
    markerLayer?.pulse(id)
  }

  /// UIKit's recognizer and the view tests use these same touch entry points.
  func beginMarkerTouch(at location: CGPoint) -> Bool {
    markerLayer?.beginTouch(at: location) ?? false
  }

  func moveMarkerTouch(at location: CGPoint) -> MarkerTouchChange {
    markerLayer?.moveTouch(at: location) ?? .released
  }

  func finishMarkerTouch(at location: CGPoint, commit: Bool, duration: TimeInterval = 0) -> Bool {
    markerLayer?.finishTouch(at: location, commit: commit, duration: duration) ?? false
  }
}

enum MarkerTouchChange: Equatable {
  case pending, moving, released
}

/// The marker layer never edits PDFKit annotations; it follows the actual PDF view's geometry.
@MainActor final class MarkerLayer: NSObject, UIGestureRecognizerDelegate {
  private weak var view: ExpoPdfMarkupView?
  let overlay = MarkerOverlayView(frame: .zero)
  private let gesture = MarkerGestureRecognizer()
  private var originalJSON: String?
  private var markers: [MarkerModel] = []
  private var pulses: [String: CFTimeInterval] = [:]
  private var displayLink: CADisplayLink?

  private struct Touch {
    let marker: MarkerModel
    let document: PDFDocument
    let initialLocation: CGPoint
    let initialPoint: CGPoint
    var moving: Bool
  }

  private var touch: Touch?

  init(view: ExpoPdfMarkupView) {
    self.view = view
    super.init()
    gesture.owner = view
    gesture.delegate = self
    gesture.delaysTouchesBegan = true
    gesture.cancelsTouchesInView = true
    gesture.isEnabled = false
    view.addGestureRecognizer(gesture)
    overlay.onActivate = { [weak view] id in view?.onMarkerPress(["id": id]) }
    overlay.frame = view.bounds
    view.addSubview(overlay)
  }

  func load(_ json: String?) {
    guard json != originalJSON else { return }
    originalJSON = json
    reloadDocument()
  }

  func reloadDocument() {
    let wasInteracting = touch != nil
    touch = nil
    pulses.removeAll()
    markers = MarkerModel.decodeSet(originalJSON)
    // Reset any admitted gesture if a host changes the set during a marker drag.
    if wasInteracting { gesture.isEnabled = false }
    let enabled = markers.contains(where: \.isInteractive)
    if gesture.isEnabled != enabled { gesture.isEnabled = enabled }
    refresh()
    updateDisplayLink()
  }

  func pulse(_ id: String) {
    guard let view, let document = view.pdfView.document,
          markers.contains(where: { $0.id == id && $0.page < document.pageCount }) else { return }
    pulses[id] = CACurrentMediaTime()
    refresh()
  }

  /// Keep the overlay above the view's editable annotation previews when a tool is enabled.
  func positionOverlay() {
    guard let view else { return }
    overlay.frame = view.bounds
    if view.subviews.last !== overlay { view.bringSubviewToFront(overlay) }
    refresh()
    updateDisplayLink()
  }

  /// Keep the outgoing page's markers attached to the same snapshot during a book turn.
  func addToBookSnapshot(_ snapshot: UIView) {
    guard let view else { return }
    refresh()
    guard !overlay.appearances.isEmpty, let marks = overlay.snapshotView(afterScreenUpdates: false) else { return }
    marks.frame = view.pdfView.convert(overlay.bounds, from: overlay)
    snapshot.clipsToBounds = true
    snapshot.addSubview(marks)
  }

  func updateDisplayLink() {
    let active = view?.window != nil && view?.pdfView.document != nil && !markers.isEmpty
    if active, displayLink == nil {
      let target = MarkerDisplayLinkTarget(layer: self)
      let link = CADisplayLink(target: target, selector: #selector(MarkerDisplayLinkTarget.tick))
      link.add(to: .main, forMode: .common)
      displayLink = link
    } else if !active {
      displayLink?.invalidate()
      displayLink = nil
    }
  }

  deinit { displayLink?.invalidate() }

  func refresh() {
    guard let view, let document = view.pdfView.document, !markers.isEmpty else {
      overlay.appearances = []
      return
    }
    let now = CACurrentMediaTime()
    pulses = pulses.filter { now - $0.value < 1 }
    let visiblePages = Set(view.pdfView.visiblePages.map { document.index(for: $0) })
    overlay.appearances = markers.compactMap { marker in
      guard visiblePages.contains(marker.page), let page = document.page(at: marker.page) else { return nil }
      let coordinates = AnnotationCoordinates(page: page)
      let native = CGPoint(x: marker.point.x, y: marker.point.y).applying(coordinates.visibleToNative)
      let center = screenPoint(native, page: page, in: view)
      let pageBounds = view.convert(view.pdfView.convert(page.bounds(for: .cropBox), from: page), from: view.pdfView)
        .offsetBy(dx: bookTranslation(in: view), dy: 0)
      let pulse = pulses[marker.id].map { start in
        UIAccessibility.isReduceMotionEnabled ? CGFloat(0.65) : CGFloat(0.15 + 0.85 * abs(sin((now - start) * .pi * 2)))
      } ?? 0
      return MarkerAppearance(marker: marker, pageBounds: pageBounds, center: center,
                              scale: view.pdfView.scaleFactor, pulse: pulse, darkPages: view.darkPages)
    }
  }

  /// Conversion uses the PDFView's model transform. While a book turn is animating, add its presentation offset.
  private func bookTranslation(in view: ExpoPdfMarkupView) -> CGFloat {
    guard view.pdfView.layer.animationKeys()?.isEmpty == false,
          let presentation = view.pdfView.layer.presentation() else { return 0 }
    return presentation.affineTransform().tx - view.pdfView.transform.tx
  }

  private func screenPoint(_ native: CGPoint, page: PDFPage, in view: ExpoPdfMarkupView) -> CGPoint {
    let point = view.convert(view.pdfView.convert(native, from: page), from: view.pdfView)
    return CGPoint(x: point.x + bookTranslation(in: view), y: point.y)
  }

  private func visiblePoint(at location: CGPoint, page: PDFPage, in view: ExpoPdfMarkupView) -> CGPoint {
    let adjusted = CGPoint(x: location.x - bookTranslation(in: view), y: location.y)
    let native = view.pdfView.convert(view.pdfView.convert(adjusted, from: view), to: page)
    return native.applying(AnnotationCoordinates(page: page).nativeToVisible)
  }

  func beginTouch(at location: CGPoint) -> Bool {
    guard let view, let document = view.pdfView.document else { return false }
    refresh()
    let nearest = overlay.appearances.filter { $0.marker.isInteractive && $0.hits(location) }.min {
      hypot($0.center.x - location.x, $0.center.y - location.y) <
        hypot($1.center.x - location.x, $1.center.y - location.y)
    }
    guard let marker = nearest?.marker, let page = document.page(at: marker.page) else { return false }
    touch = Touch(marker: marker, document: document, initialLocation: location,
                  initialPoint: visiblePoint(at: location, page: page, in: view), moving: false)
    return true
  }

  func moveTouch(at location: CGPoint) -> MarkerTouchChange {
    guard var active = touch, let view, active.document === view.pdfView.document,
          let page = active.document.page(at: active.marker.page),
          let index = markers.firstIndex(where: { $0.id == active.marker.id }) else { return .released }
    if !active.moving {
      guard hypot(location.x - active.initialLocation.x, location.y - active.initialLocation.y) >= 8 else {
        return .pending
      }
      guard active.marker.movable == true else {
        touch = nil
        return .released
      }
      active.moving = true
      touch = active
    }
    let point = visiblePoint(at: location, page: page, in: view)
    let bounds = AnnotationCoordinates(page: page).visibleBounds
    let x = active.marker.point.x + point.x - active.initialPoint.x
    let y = active.marker.point.y + point.y - active.initialPoint.y
    markers[index].point = AnnotationPoint(x: min(max(x, bounds.minX), bounds.maxX),
                                           y: min(max(y, bounds.minY), bounds.maxY))
    refresh()
    return .moving
  }

  func finishTouch(at location: CGPoint, commit: Bool, duration: TimeInterval) -> Bool {
    guard let view, let active = touch, active.document === view.pdfView.document,
          let index = markers.firstIndex(where: { $0.id == active.marker.id }) else {
      touch = nil
      return false
    }
    defer { touch = nil }
    if !commit {
      markers[index] = active.marker
      refresh()
      return active.moving
    }
    switch moveTouch(at: location) {
    case .released:
      return false
    case .pending:
      guard active.marker.pressable == true, duration < 0.5 else { return false }
      view.onMarkerPress(["id": active.marker.id])
    case .moving:
      let marker = markers[index]
      view.onMarkerMoved(["id": marker.id, "page": marker.page, "point": ["x": marker.point.x, "y": marker.point.y]])
    }
    return true
  }

  func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
    // UIKit holds back all competing gestures, including PDFKit's private link and zoom recognizers,
    // until the marker recognizer has either admitted a press/drag or failed and released the touch.
    guard let view, let otherView = other.view else { return false }
    return otherView === view || otherView.isDescendant(of: view)
  }
}

/// The display link keeps the visual layer aligned with scrolling, pinch zoom and animated book turns.
/// Its target is weak so neither a retained display link nor an off-screen view keeps the layer alive.
@MainActor private final class MarkerDisplayLinkTarget: NSObject {
  weak var layer: MarkerLayer?
  init(layer: MarkerLayer) {
    self.layer = layer
  }

  @objc func tick() {
    layer?.refresh()
  }
}

/// A marker tap must win before a PDF link, edge tap or tool runs. Direct ink/markup views also
/// wait for this recognizer to fail; a non-movable marker releases the touch when a drag begins.
private final class MarkerGestureRecognizer: UIGestureRecognizer {
  weak var owner: ExpoPdfMarkupView?
  private var activeTouch: UITouch?
  private var startedAt: TimeInterval = 0

  override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
    guard activeTouch == nil, touches.count == 1, let touch = touches.first, let owner,
          owner.beginMarkerTouch(at: touch.location(in: owner)) else {
      if let activeTouch, let owner { _ = owner.finishMarkerTouch(at: activeTouch.location(in: owner), commit: false) }
      state = state == .possible ? .failed : .cancelled
      return
    }
    activeTouch = touch
    startedAt = touch.timestamp
  }

  override func touchesMoved(_ touches: Set<UITouch>, with _: UIEvent) {
    guard let activeTouch, touches.contains(activeTouch), let owner else { return }
    switch owner.moveMarkerTouch(at: activeTouch.location(in: owner)) {
    case .pending: break
    case .moving: state = state == .possible ? .began : .changed
    case .released: state = state == .possible ? .failed : .cancelled
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent) {
    guard let activeTouch, touches.contains(activeTouch), let owner else { return }
    let consumed = owner.finishMarkerTouch(at: activeTouch.location(in: owner), commit: true,
                                           duration: activeTouch.timestamp - startedAt)
    state = consumed ? .ended : .failed
  }

  override func touchesCancelled(_: Set<UITouch>, with _: UIEvent) {
    if let activeTouch, let owner { _ = owner.finishMarkerTouch(at: activeTouch.location(in: owner), commit: false) }
    state = state == .possible ? .failed : .cancelled
  }

  override func reset() {
    super.reset()
    if let activeTouch, let owner { _ = owner.finishMarkerTouch(at: activeTouch.location(in: owner), commit: false) }
    activeTouch = nil
  }
}
