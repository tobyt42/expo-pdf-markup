import PDFKit
import UIKit

/// Renders the document's own content into opaque, screen-resolution tiles of the page overlay.
/// The underlying PDFKit document and view remain in place, preserving gestures, links, scroll
/// position and zoom when dark pages are switched on or off.
final class DarkPagePainter: NSObject, CALayerDelegate {
  weak var page: PDFPage?
  var pageToOverlay = CGAffineTransform.identity

  func action(for _: CALayer, forKey _: String) -> CAAction? {
    NSNull()
  }

  func draw(_ layer: CALayer, in context: CGContext) {
    guard let page, let pageRef = page.pageRef else { return }
    let crop = page.bounds(for: .cropBox)
    context.saveGState()
    context.translateBy(x: -layer.frame.minX, y: -layer.frame.minY)
    context.concatenate(pageToOverlay)
    context.clip(to: crop)
    context.setFillColor(UIColor.white.cgColor)
    context.fill(crop)
    context.drawPDFPage(pageRef)
    // CGPDFPage includes the document's content stream. PDFKit holds embedded annotation
    // appearances separately. Paint those too before changing the page colours.
    let tileInPage = layer.frame.applying(pageToOverlay.inverted())
    for annotation in page.annotations where annotation.bounds.intersects(tileInPage) &&
      !AnnotationSerializer.isModuleManaged(annotation) && annotation.shouldDisplay {
      annotation.draw(with: .cropBox, in: context)
    }
    context.setBlendMode(.difference)
    context.setFillColor(UIColor.white.cgColor)
    context.fill(crop)
    context.setBlendMode(.normal)
    context.setFillColor(UIColor(white: 0.5, alpha: 0.19).cgColor)
    context.fill(crop)
    context.restoreGState()
  }
}
