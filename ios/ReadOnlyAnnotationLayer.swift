import PDFKit
import UIKit

/// A host app's separately supplied annotation set. IDs in this set are never used as keys.
final class ReadOnlyAnnotationLayer {
  private(set) var annotationsByPage: [Int: [AnnotationModel]] = [:]
  private(set) var opacity: CGFloat = 1

  private var currentJSON: String?
  private var nativePages: [(PDFPage, [PDFAnnotation])] = []
  private var hiddenAnnotationCounts: [ObjectIdentifier: Int] = [:]

  func load(_ json: String?) -> Bool {
    guard json != currentJSON else { return false }
    currentJSON = json
    let models = json.flatMap(AnnotationSerializer.deserialize(from:))?.annotations ?? []
    let grouped = Dictionary(grouping: models, by: \.page)
    guard annotationsByPage != grouped else { return false }
    annotationsByPage = grouped
    return true
  }

  func setOpacity(_ value: CGFloat) -> Bool {
    let clamped = value.isNaN ? 1 : min(max(value, 0), 1)
    guard opacity != clamped else { return false }
    opacity = clamped
    return true
  }

  /// PDFKit may create a second page overlay before retiring the first during a
  /// display-mode change. Both overlays need the original appearance, and the last
  /// overlay restoring it is responsible for making the native object visible again.
  func shouldRenderAppearance(_ annotation: PDFAnnotation) -> Bool {
    annotation.shouldDisplay || hiddenAnnotationCounts[ObjectIdentifier(annotation)] != nil
  }

  func suppressNativeAppearance(_ annotation: PDFAnnotation) -> Bool {
    let key = ObjectIdentifier(annotation)
    if let count = hiddenAnnotationCounts[key] {
      hiddenAnnotationCounts[key] = count + 1
      return false
    }
    guard annotation.shouldDisplay else { return false }
    hiddenAnnotationCounts[key] = 1
    annotation.shouldDisplay = false
    return true
  }

  func restoreNativeAppearance(_ annotation: PDFAnnotation) -> Bool {
    let key = ObjectIdentifier(annotation)
    guard let count = hiddenAnnotationCounts[key] else { return false }
    if count > 1 {
      hiddenAnnotationCounts[key] = count - 1
      return false
    }
    hiddenAnnotationCounts[key] = nil
    annotation.shouldDisplay = true
    return true
  }

  /// iOS 15 has no page overlay provider. It already draws editable ink through PDFKit,
  /// so use its native annotation order and keep the read-only objects outside our editable set.
  func applyNative(to document: PDFDocument) {
    for (page, annotations) in nativePages {
      for annotation in annotations {
        page.removeAnnotation(annotation)
      }
    }
    nativePages.removeAll()

    for (index, models) in annotationsByPage {
      guard index >= 0, index < document.pageCount, let page = document.page(at: index) else { continue }
      let readOnly = models.compactMap { model -> PDFAnnotation? in
        let annotation = AnnotationSerializer.toPDFAnnotation(model, pageBounds: page.bounds(for: .cropBox),
                                                              pageRotation: page.rotation)
        annotation?.setValue(false, forAnnotationKey: PDFAnnotationKey(rawValue: AnnotationSerializer.ownershipKey))
        if let stamp = annotation as? StampPDFAnnotation {
          stamp.drawingOpacity = opacity
        } else if let annotation, annotation.type == "FreeText", let color = annotation.fontColor {
          annotation.fontColor = color.withAlphaComponent(color.cgColor.alpha * opacity)
        } else if let annotation {
          annotation.color = annotation.color.withAlphaComponent(annotation.color.cgColor.alpha * opacity)
        }
        if opacity == 0 { annotation?.shouldDisplay = false }
        return annotation
      }
      guard !readOnly.isEmpty else { continue }
      let editable = page.annotations.filter(AnnotationSerializer.isModuleManaged)
      editable.forEach(page.removeAnnotation)
      readOnly.forEach(page.addAnnotation)
      editable.forEach(page.addAnnotation)
      nativePages.append((page, readOnly))
    }
  }
}

/// Drawing copies of the editable non-ink annotations and of the read-only set.
/// They belong to a scratch page in visible coordinates, so PDFKit's appearance renderers
/// can draw them (including free text and emoji) into the same sharp tiles as editable ink.
/// The live document's annotation objects remain available to editing and serialization.
final class AnnotationOverlayContent {
  private struct Mark {
    let annotation: PDFAnnotation
    let stroke: InkStroke?
    let visibleBounds: CGRect
    let isReadOnly: Bool
    let highlightBounds: CGRect?

    init?(annotation: PDFAnnotation, isReadOnly: Bool, darkPages: Bool) {
      self.annotation = annotation
      stroke = (annotation as? InkPDFAnnotation)?.pageStrokes()
      if annotation is InkPDFAnnotation, stroke == nil { return nil }
      visibleBounds = stroke?.paintedBounds ?? annotation.bounds.insetBy(dx: -1, dy: -1)
      self.isReadOnly = isReadOnly
      highlightBounds = darkPages && annotation.type == "Highlight" ? annotation.bounds : nil
    }

    func draw(in context: CGContext, opacity: CGFloat) {
      context.saveGState()
      context.setAlpha(isReadOnly ? opacity : 1)
      context.beginTransparencyLayer(auxiliaryInfo: nil)
      if let stroke {
        stroke.draw(in: context)
      } else if let highlightBounds {
        context.setFillColor(annotation.color.cgColor)
        context.fill(highlightBounds)
      } else {
        annotation.draw(with: .cropBox, in: context)
      }
      context.endTransparencyLayer()
      context.restoreGState()
    }
  }

  let coordinates: AnnotationCoordinates
  let readOnly: [AnnotationModel]
  let editable: [AnnotationModel]
  var opacity: CGFloat
  let darkPages: Bool
  private let scratchDocument: PDFDocument
  private let marks: [Mark]

  init?(coordinates: AnnotationCoordinates, readOnly: [AnnotationModel], editable: [AnnotationModel],
        opacity: CGFloat, darkPages: Bool = false) {
    let bounds = coordinates.visibleBounds
    guard !bounds.isEmpty else { return nil }
    let blank = UIGraphicsPDFRenderer(bounds: bounds).pdfData { $0.beginPage() }
    guard let document = PDFDocument(data: blank), let page = document.page(at: 0) else { return nil }

    self.coordinates = coordinates
    self.readOnly = readOnly
    self.editable = editable
    self.opacity = opacity
    self.darkPages = darkPages
    scratchDocument = document

    // Ink is above the other annotation types within each layer, like the editable
    // set's existing live view. Every read-only mark precedes all editable ones.
    let orderedReadOnly = readOnly.filter { $0.type != "ink" } + readOnly.filter { $0.type == "ink" }
    let ordered = orderedReadOnly.map { ($0, true) } + editable.map { ($0, false) }
    marks = ordered.compactMap { model, isReadOnly in
      guard let annotation = AnnotationSerializer.toPDFAnnotation(model, pageBounds: bounds, darkPages: darkPages)
      else { return nil }
      page.addAnnotation(annotation)
      return Mark(annotation: annotation, isReadOnly: isReadOnly, darkPages: darkPages)
    }
  }

  var nativeBounds: [CGRect] {
    marks.map { $0.visibleBounds.applying(coordinates.visibleToNative) }
  }

  func draw(in context: CGContext, tileInPage: CGRect) {
    let visibleTile = tileInPage.applying(coordinates.nativeToVisible)
    context.saveGState()
    context.concatenate(coordinates.visibleToNative)
    for mark in marks where mark.visibleBounds.intersects(visibleTile) {
      mark.draw(in: context, opacity: opacity)
    }
    context.restoreGState()
  }
}
