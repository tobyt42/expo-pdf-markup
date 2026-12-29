import PDFKit
import UIKit

struct ViewPosition: Codable, Equatable {
  let page: Int
  let point: AnnotationPoint
  let zoom: CGFloat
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
    let fit = pdfView.scaleFactorForSizeToFit
    guard fit.isFinite, fit > 0 else { return nil }
    return pdfView.scaleFactor / fit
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
    let preservedZoom = positionZoom
    let animate = target.animated && !UIAccessibility.isReduceMotionEnabled
    let slide = isBookMode ? preparePositionPageSlide(to: page, animated: animate) : nil
    if let desiredZoom = target.zoom ?? (isBookMode ? preservedZoom : nil) {
      let fit = pdfView.scaleFactorForSizeToFit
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
