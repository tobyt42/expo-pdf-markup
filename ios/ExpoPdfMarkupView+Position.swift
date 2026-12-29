import PDFKit
import UIKit

struct ViewPosition: Codable, Equatable {
  let page: Int
  let point: AnnotationPoint
  let zoom: CGFloat
}

struct PositionFitLayout: Hashable {
  let document: ObjectIdentifier
  /// Book pages of equal visible size share the same fitted scale, even across a jump.
  /// Continuous mode fits the whole document and has no individual page size.
  let pageSize: CGSize?
  let size: CGSize
}

extension ExpoPdfMarkupView {
  func getPosition() -> ViewPosition? {
    cancelPositionMove()
    guard let document = pdfView.document,
          let page = pdfView.page(for: .zero, nearest: true),
          let zoom = positionZoom else { return nil }
    let point = pdfView.convert(CGPoint.zero, to: page).applying(AnnotationCoordinates(page: page).nativeToVisible)
    return ViewPosition(page: document.index(for: page), point: AnnotationPoint(x: point.x, y: point.y), zoom: zoom)
  }

  func showPoint(
    page: Int, point: AnnotationPoint, topInset: CGFloat, animated: Bool, completion: @escaping (Bool) -> Void
  ) {
    moveToPosition(PositionTarget(page: page, point: point, topInset: topInset, zoom: nil, animated: animated),
                   completion: completion)
  }

  func restorePosition(_ position: ViewPosition, animated: Bool, completion: @escaping (Bool) -> Void) {
    moveToPosition(PositionTarget(page: position.page, point: position.point, topInset: 0,
                                  zoom: position.zoom, animated: animated), completion: completion)
  }

  func cancelPositionMove() {
    let move = positionMove
    positionMove = nil
    move?.cancel()
  }

  private var positionZoom: CGFloat? {
    guard let fit = positionFitScale() else { return nil }
    return pdfView.scaleFactor / fit
  }

  private var positionFitLayout: PositionFitLayout? {
    guard let document = pdfView.document else { return nil }
    let page = isBookMode ? pdfView.currentPage : nil
    let size = pdfView.bounds.size
    guard size.width > 0, size.height > 0 else { return nil }
    return PositionFitLayout(document: ObjectIdentifier(document),
                             pageSize: page.map { AnnotationCoordinates(page: $0).visibleBounds.size }, size: size)
  }

  /// PDFKit's scaleFactorForSizeToFit can include changing safe-area insets, even for a
  /// PDFView whose fitted page actually uses its full bounds. Remember the displayed fit
  /// for this layout so a scroll or changing safe-area inset cannot change the reported zoom.
  func rememberPositionFit() {
    guard pdfView.autoScales, let layout = positionFitLayout, positionFits[layout] == nil else { return }
    let scale = pdfView.scaleFactor
    // Layout and autoScales can change before the new displayed scale has taken effect.
    // Capture only when the page is actually fitted, including PDFKit versions which fit
    // inside the safe area and versions which use the whole view.
    let reportedFit = pdfView.scaleFactorForSizeToFit
    guard scale.isFinite, scale > 0,
          abs(scale - reportedFit) < 0.001 || fullBoundsFit(layout).map({ abs(scale - $0) < 0.001 }) == true else {
      return
    }
    positionFits[layout] = scale
  }

  private func positionFitScale() -> CGFloat? {
    guard let layout = positionFitLayout else { return nil }
    if let scale = positionFits[layout] { return scale }

    let scale = pdfView.autoScales ? pdfView.scaleFactor : fullBoundsFit(layout)
    guard let scale, scale.isFinite, scale > 0 else { return nil }
    positionFits[layout] = scale
    return scale
  }

  private func fullBoundsFit(_ layout: PositionFitLayout) -> CGFloat? {
    guard let document = pdfView.document else { return nil }
    if let visible = layout.pageSize {
      return min(layout.size.width / visible.width, layout.size.height / visible.height)
    }
    // Continuous vertical layout fits the widest visible page. This is also the fallback
    // when PDFKit has not notified the view of its displayed fitted scale.
    let widest = (0 ..< document.pageCount).lazy.compactMap { document.page(at: $0) }
      .map { AnnotationCoordinates(page: $0).visibleBounds.width }.max() ?? 0
    return widest > 0 ? layout.size.width / widest : nil
  }

  private func moveToPosition(_ target: PositionTarget, completion: @escaping (Bool) -> Void) {
    cancelPositionMove()
    guard let document = pdfView.document, target.page >= 0, target.page < document.pageCount,
          let page = document.page(at: target.page), target.point.x.isFinite, target.point.y.isFinite,
          target.topInset.isFinite, target.zoom.map({ $0.isFinite && $0 > 0 }) ?? true else {
      completion(false)
      return
    }
    cancelAreaMarkup()
    let changesBookPage = isBookMode && pdfView.currentPage !== page
    let preservedZoom = changesBookPage ? positionZoom : nil
    let animate = target.animated && !UIAccessibility.isReduceMotionEnabled
    let slide = isBookMode ? preparePositionPageSlide(to: page, animated: animate) : nil
    if let desiredZoom = target.zoom ?? preservedZoom, let fit = positionFitScale() {
      let scale = min(max(fit * desiredZoom, pdfView.minScaleFactor), pdfView.maxScaleFactor)
      if abs(pdfView.scaleFactor - scale) > 0.0001 {
        pdfView.scaleFactor = scale
      }
    }
    // PDFKit's layoutDocumentView() resets a manually zoomed book page to fit.
    pdfView.layoutIfNeeded()
    guard let scroll = pdfScrollView else {
      slide?.finish()
      completion(false)
      return
    }
    let nativePoint = CGPoint(x: target.point.x, y: target.point.y)
      .applying(AnnotationCoordinates(page: page).visibleToNative)
    let viewPoint = pdfView.convert(nativePoint, from: page)
    let offset = positionOffset(for: viewPoint, scroll: scroll, topInset: target.topInset, restore: target.zoom != nil)
    if animate, offset != scroll.contentOffset || slide != nil {
      let move = PositionMove(scroll: scroll, target: offset, slide: slide) { [weak self] arrived in
        self?.positionMove = nil
        completion(arrived)
      }
      positionMove = move
      move.start()
    } else {
      scroll.setContentOffset(offset, animated: false)
      completion(true)
    }
  }

  private func preparePositionPageSlide(to page: PDFPage, animated: Bool) -> PositionPageSlide? {
    finishBookAnimation()
    pdfView.transform = .identity
    guard pdfView.currentPage !== page else { return nil }
    let slide: PositionPageSlide?
    if animated, window != nil, let document = pdfView.document, let current = pdfView.currentPage {
      let direction: CGFloat = document.index(for: page) > document.index(for: current) ? 1 : -1
      let snapshot = pdfView.snapshotView(afterScreenUpdates: false)
      if let snapshot {
        snapshot.frame = pdfView.frame
        snapshot.isUserInteractionEnabled = false
        addSubview(snapshot)
      }
      slide = PositionPageSlide(incoming: pdfView, outgoing: snapshot, displacement: direction * pdfView.bounds.width)
    } else {
      slide = nil
    }
    pdfView.go(to: page)
    return slide
  }

  private func positionOffset(for target: CGPoint, scroll: UIScrollView, topInset: CGFloat, restore: Bool) -> CGPoint {
    var horizontalDelta: CGFloat = 0
    if restore || target.x < 0 {
      horizontalDelta = target.x
    } else if target.x >= pdfView.bounds.width {
      horizontalDelta = target.x - pdfView.bounds.width + 1
    }
    let inset = scroll.adjustedContentInset
    let minimum = CGPoint(x: -inset.left, y: -inset.top)
    let maximum = CGPoint(x: max(minimum.x, scroll.contentSize.width - scroll.bounds.width + inset.right),
                          y: max(minimum.y, scroll.contentSize.height - scroll.bounds.height + inset.bottom))
    return CGPoint(x: min(maximum.x, max(minimum.x, scroll.contentOffset.x + horizontalDelta)),
                   y: min(maximum.y, max(minimum.y, scroll.contentOffset.y + target.y - topInset)))
  }
}

private struct PositionTarget {
  let page: Int
  let point: AnnotationPoint
  let topInset: CGFloat
  let zoom: CGFloat?
  let animated: Bool
}

/// The same directional slide as a book turn, while the destination keeps its zoom.
struct PositionPageSlide {
  let incoming: UIView
  let outgoing: UIView?
  let displacement: CGFloat

  func advance(_ progress: CGFloat) {
    incoming.transform = CGAffineTransform(translationX: displacement * (1 - progress), y: 0)
    outgoing?.transform = CGAffineTransform(translationX: -displacement * progress, y: 0)
  }

  func finish() {
    incoming.transform = .identity
    outgoing?.removeFromSuperview()
  }
}

/// Scrolls one frame at a time so an interruption leaves the view where the reader saw it.
final class PositionMove {
  private weak var scroll: UIScrollView?
  private let origin: CGPoint
  private let target: CGPoint
  private let slide: PositionPageSlide?
  private let completion: (Bool) -> Void
  private var link: CADisplayLink?
  private var startTime: CFTimeInterval = 0

  init(scroll: UIScrollView, target: CGPoint, slide: PositionPageSlide?, completion: @escaping (Bool) -> Void) {
    self.scroll = scroll
    origin = scroll.contentOffset
    self.target = target
    self.slide = slide
    self.completion = completion
  }

  func start() {
    slide?.advance(0)
    startTime = CACurrentMediaTime()
    let link = CADisplayLink(target: self, selector: #selector(advance(_:)))
    self.link = link
    link.add(to: .main, forMode: .common)
  }

  func cancel() {
    finish(arrived: false)
  }

  @objc private func advance(_ displayLink: CADisplayLink) {
    guard let scroll else {
      finish(arrived: false)
      return
    }
    let progress = min(1, max(0, (displayLink.timestamp - startTime) / BookMode.turnDuration))
    let eased = CGFloat(1 - pow(1 - progress, 3))
    scroll.setContentOffset(CGPoint(x: origin.x + (target.x - origin.x) * eased,
                                    y: origin.y + (target.y - origin.y) * eased), animated: false)
    slide?.advance(eased)
    if progress == 1 { finish(arrived: true) }
  }

  private func finish(arrived: Bool) {
    guard let link else { return }
    link.invalidate()
    self.link = nil
    slide?.finish()
    completion(arrived)
  }
}
