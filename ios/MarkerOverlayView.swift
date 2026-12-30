import ExpoModulesCore
import UIKit

/// Marker and label geometry in view points, shared by drawing, hit testing and accessibility.
struct MarkerAppearance: Equatable {
  let marker: MarkerModel
  let pageBounds: CGRect
  let circle: CGRect
  let labelBounds: CGRect?
  let fontSize: CGFloat
  let pulse: CGFloat
  let darkPages: Bool

  @MainActor init(marker: MarkerModel, pageBounds: CGRect, center: CGPoint, scale: CGFloat, pulse: CGFloat, darkPages: Bool = false) {
    self.marker = marker
    self.pageBounds = pageBounds
    self.pulse = pulse
    self.darkPages = darkPages
    let size = marker.diameter * scale
    circle = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
    fontSize = size * 0.45
    labelBounds = Self.makeLabelBounds(marker.label, circle: circle, page: pageBounds, fontSize: fontSize)
  }

  var center: CGPoint {
    CGPoint(x: circle.midX, y: circle.midY)
  }

  private var circleHitBounds: CGRect {
    circle.insetBy(dx: min(0, (circle.width - 44) / 2), dy: min(0, (circle.height - 44) / 2))
  }

  var hitBounds: CGRect {
    circleHitBounds.union(labelBounds ?? .null)
  }

  func hits(_ point: CGPoint) -> Bool {
    circleHitBounds.contains(point) || (labelBounds?.contains(point) ?? false)
  }

  @MainActor private static func makeLabelBounds(
    _ label: String?, circle: CGRect, page: CGRect, fontSize: CGFloat
  ) -> CGRect? {
    guard let label, !label.isEmpty, fontSize > 0 else { return nil }
    let gap = fontSize * 0.4
    let left = circle.minX - page.minX - gap
    let right = page.maxX - circle.maxX - gap
    let onRight = right >= left
    let available = max(left, right)
    let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
    let textSize = (label as NSString).size(withAttributes: [.font: font])
    let width = min(available, textSize.width + gap * 2)
    guard width > 0 else { return nil }
    let height = min(page.height, textSize.height + gap)
    return CGRect(x: onRight ? circle.maxX + gap : circle.minX - gap - width,
                  y: min(max(circle.midY - height / 2, page.minY), page.maxY - height),
                  width: width, height: height)
  }

  @MainActor func draw(in context: CGContext) {
    guard circle.width > 0 else { return }
    context.saveGState()
    defer { context.restoreGState() }
    context.clip(to: pageBounds)
    context.setAlpha(marker.alpha)
    let originalColor = (try? UIColor.convert(from: marker.color.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)))
      ?? .black
    let color = darkPages ? DarkPageColor.lighten(originalColor) : originalColor
    let paper = darkPages ? DarkPageColor.paper : .white
    let outlined = marker.variant == "outlined"
    let strokeWidth = circle.width * 0.08
    let shape = UIBezierPath(ovalIn: circle.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2))
    (outlined ? paper : color).setFill()
    shape.fill()
    if outlined {
      color.setStroke()
      shape.lineWidth = strokeWidth
      shape.stroke()
    }
    if marker.selected == true || pulse > 0 {
      let expansion = strokeWidth * (1.3 + pulse * 2)
      let ring = UIBezierPath(ovalIn: circle.insetBy(dx: -expansion, dy: -expansion))
      color.setStroke()
      ring.lineWidth = strokeWidth
      ring.stroke()
    }
    let foreground = outlined ? color : contrastingColor(color)
    drawContent(foreground)
    drawLabel(color: color)
  }

  private func contrastingColor(_ color: UIColor) -> UIColor {
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    color.getRed(&r, green: &g, blue: &b, alpha: nil)
    func linear(_ channel: CGFloat) -> CGFloat {
      channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
    let luminance = linear(r) * 0.2126 + linear(g) * 0.7152 + linear(b) * 0.0722
    return luminance > 0.179 ? .black : .white
  }

  @MainActor private func drawContent(_ color: UIColor) {
    let s = circle.width
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: circle.minX + x * s, y: circle.minY + y * s)
    }
    let path = UIBezierPath()
    switch marker.icon {
    case "arrow-back", "arrow-forward":
      let back = marker.icon == "arrow-back"
      let x = back ? 0.25 : 0.75
      let arrow = back ? 0.47 : 0.53
      path.move(to: point(0.25, 0.5))
      path.addLine(to: point(0.75, 0.5))
      path.move(to: point(arrow, 0.28))
      path.addLine(to: point(x, 0.5))
      path.addLine(to: point(arrow, 0.72))
    case "flag":
      path.move(to: point(0.32, 0.76))
      path.addLine(to: point(0.32, 0.24))
      path.addLine(to: point(0.73, 0.24))
      path.addLine(to: point(0.62, 0.43))
      path.addLine(to: point(0.73, 0.61))
      path.addLine(to: point(0.32, 0.61))
    default:
      let text = String((marker.text ?? "").prefix(3))
      let font = UIFont.systemFont(ofSize: s * (text.count > 2 ? 0.32 : 0.45), weight: .semibold)
      let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
      let size = (text as NSString).size(withAttributes: attrs)
      (text as NSString).draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2),
                              withAttributes: attrs)
      return
    }
    path.lineWidth = s * 0.08
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    color.setStroke()
    path.stroke()
  }

  @MainActor private func drawLabel(color: UIColor) {
    guard let label = marker.label, let labelBounds else { return }
    (darkPages ? DarkPageColor.paper : UIColor.white).setFill()
    UIBezierPath(roundedRect: labelBounds, cornerRadius: fontSize * 0.25).fill()
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    paragraph.alignment = .center
    let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    let height = font.lineHeight
    let text = CGRect(x: labelBounds.minX + fontSize * 0.2, y: labelBounds.midY - height / 2,
                      width: max(0, labelBounds.width - fontSize * 0.4), height: height)
    (label as NSString).draw(with: text, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                             attributes: attrs, context: nil)
  }
}

/// The overlay never participates in hit testing; a gesture on the owning view handles marker touch priority.
final class MarkerOverlayView: UIView {
  var appearances: [MarkerAppearance] = [] {
    didSet {
      if appearances != oldValue { setNeedsDisplay(); updateAccessibility() }
    }
  }

  var onActivate: ((String) -> Void)?
  private var accessibilityByID: [String: MarkerAccessibilityElement] = [:]

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    isAccessibilityElement = false
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func point(inside _: CGPoint, with _: UIEvent?) -> Bool {
    false
  }

  override func draw(_: CGRect) {
    guard let context = UIGraphicsGetCurrentContext() else { return }
    for appearance in appearances {
      appearance.draw(in: context)
    }
  }

  private func updateAccessibility() {
    let readable = appearances.filter {
      ($0.marker.pressable == true || $0.marker.accessibilityLabel != nil) && $0.hitBounds.intersects(bounds)
    }.sorted {
      if $0.marker.page != $1.marker.page { return $0.marker.page < $1.marker.page }
      if $0.marker.point.y != $1.marker.point.y { return $0.marker.point.y > $1.marker.point.y }
      return $0.marker.point.x < $1.marker.point.x
    }
    var next: [String: MarkerAccessibilityElement] = [:]
    accessibilityElements = readable.map { appearance in
      let marker = appearance.marker
      let element = accessibilityByID[marker.id] ?? MarkerAccessibilityElement(accessibilityContainer: self)
      element.accessibilityLabel = marker.accessibilityLabel ?? marker.label ?? marker.text ?? marker.id
      element.accessibilityTraits = marker.pressable == true ? .button : .staticText
      element.accessibilityFrameInContainerSpace = appearance.hitBounds.intersection(bounds)
      element.activate = marker.pressable == true ? { [weak self] in self?.onActivate?(marker.id) } : nil
      next[marker.id] = element
      return element
    }
    accessibilityByID = next
  }
}

private final class MarkerAccessibilityElement: UIAccessibilityElement {
  var activate: (() -> Void)?

  override func accessibilityActivate() -> Bool {
    guard let activate else { return false }
    activate()
    return true
  }
}
