import PDFKit
import UIKit

/// Renders a text glyph (e.g. an emoji, or a plain character like `"f"`) as a PDFKit annotation.
/// Data (`text`) round-trips via `setValue(forAnnotationKey:)`, matching the `_id`/`_color`
/// convention in `AnnotationSerializer`, so this subclass stays a pure rendering concern. The
/// `_color` key (already tagged by `tagAsModuleManaged`) is reused here as the glyph's fill color.
final class StampPDFAnnotation: PDFAnnotation {
  var drawingOpacity: CGFloat = 1

  private static let textKey = PDFAnnotationKey(rawValue: "_stampText")
  private static let colorKey = PDFAnnotationKey(rawValue: "_color")

  /// Glyph images by text and color. PDFKit draws annotations on several threads at once (the
  /// live view, thumbnails and the background page analysis of every open document), so every
  /// access holds `textImageCacheLock`.
  private static var textImageCache: [String: CGImage] = [:]
  private static let textImageCacheLock = NSLock()

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  override init(bounds: CGRect, forType type: PDFAnnotationSubtype, withProperties properties: [AnyHashable: Any]?) {
    super.init(
      bounds: bounds.insetBy(
        dx: -AnnotationCoordinates.appearancePadding,
        dy: -AnnotationCoordinates.appearancePadding
      ),
      forType: type,
      withProperties: properties
    )
  }

  var contentBounds: CGRect {
    bounds.insetBy(dx: AnnotationCoordinates.appearancePadding, dy: AnnotationCoordinates.appearancePadding)
  }

  func setStampText(_ text: String) {
    setValue(text, forAnnotationKey: Self.textKey)
  }

  var stampText: String? {
    value(forAnnotationKey: Self.textKey) as? String
  }

  override func draw(with box: PDFDisplayBox, in context: CGContext) {
    guard let text = stampText else { return }
    let colorHex = (value(forAnnotationKey: Self.colorKey) as? String) ?? "#000000"
    guard let cgImage = Self.image(forText: text, colorHex: colorHex) else { return }

    let coordinates = page.map {
      AnnotationCoordinates(bounds: $0.bounds(for: box), rotation: $0.rotation)
    } ?? AnnotationCoordinates(bounds: .zero)
    let visibleBounds = contentBounds.applying(coordinates.nativeToVisible)
    context.saveGState()
    coordinates.prepareForDrawing(in: context, annotationBounds: bounds)
    if drawingOpacity != 1 { context.setAlpha(drawingOpacity) }
    context.draw(cgImage, in: visibleBounds)
    context.restoreGState()
  }

  private static func image(forText text: String, colorHex: String) -> CGImage? {
    let cacheKey = "\(text)|\(colorHex)"
    if let cached = textImageCacheLock.withLock({ textImageCache[cacheKey] }) {
      return cached
    }
    let color = AnnotationSerializer.colorFromHex(colorHex) ?? .black
    let size = CGSize(width: 256, height: 256)
    let renderer = UIGraphicsImageRenderer(size: size)
    let rendered = renderer.image { _ in
      let font = UIFont.systemFont(ofSize: size.height * 0.8)
      let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
      let textSize = (text as NSString).size(withAttributes: attrs)
      let origin = CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2)
      (text as NSString).draw(at: origin, withAttributes: attrs)
    }
    guard let cgImage = rendered.cgImage else { return nil }
    textImageCacheLock.withLock { textImageCache[cacheKey] = cgImage }
    return cgImage
  }
}

extension ExpoPdfMarkupView {
  // MARK: - Stamp

  func setupStampGesture() {
    guard stampTapGesture == nil else { return }
    let tap = UITapGestureRecognizer(target: self, action: #selector(handleStampTap(_:)))
    tap.delegate = self
    pdfView.addGestureRecognizer(tap)
    stampTapGesture = tap
  }

  func removeStampGesture() {
    if let gesture = stampTapGesture {
      pdfView.removeGestureRecognizer(gesture)
      stampTapGesture = nil
    }
  }

  @objc func handleStampTap(_ gesture: UITapGestureRecognizer) {
    guard let text = stampText else { return }
    let location = gesture.location(in: pdfView)
    guard let page = pdfView.page(for: location, nearest: true) else { return }
    let pdfPoint = pdfView.convert(location, to: page)

    let half = stampSize / 2
    var model = AnnotationModel(
      id: UUID().uuidString,
      type: "stamp",
      page: 0,
      color: annotationColor,
      createdAt: Date().timeIntervalSince1970
    )
    model.bounds = AnnotationBounds(
      CGRect(x: pdfPoint.x - half, y: pdfPoint.y - half, width: stampSize, height: stampSize)
    )
    model.text = text

    guard let annotation = AnnotationSerializer.toPDFAnnotation(model) else { return }
    page.addAnnotation(annotation)
    emitAnnotationsChanged()
  }
}
