import UIKit

/// Display-only colours for the dark page and its marks. The host's models keep their own colours.
enum DarkPageColor {
  static let paper = UIColor(white: 24.0 / 255, alpha: 1)

  static func convert(_ hex: String) -> String {
    guard hex.hasPrefix("#") else { return hex }
    let digits = String(hex.dropFirst())
    guard [3, 4, 6, 8].contains(digits.count), digits.utf8.allSatisfy({
      (48 ... 57).contains($0) || (65 ... 70).contains($0) || (97 ... 102).contains($0)
    }) else { return hex }
    let full = digits.count <= 4 ? digits.map { String(repeating: $0, count: 2) }.joined() : digits
    guard let rgb = UInt64(full.prefix(6), radix: 16) else { return hex }
    let converted = lightenedRGB(red: CGFloat((rgb >> 16) & 255) / 255,
                                 green: CGFloat((rgb >> 8) & 255) / 255,
                                 blue: CGFloat(rgb & 255) / 255)
    /// Correct only floating-point roundoff at an exact half; round halves up.
    func byte(_ value: CGFloat) -> Int {
      Int(floor(value * 255 + 0.5 + 1e-10))
    }
    let result = String(format: "#%02X%02X%02X", byte(converted.red), byte(converted.green), byte(converted.blue))
    return full.count == 8 ? result + full.suffix(2).uppercased() : result
  }

  /// HSL lightening preserves hue, saturation and alpha, including for non-hex marker colours.
  static func lighten(_ color: UIColor) -> UIColor {
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return color }
    let rgb = lightenedRGB(red: red, green: green, blue: blue)
    return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
  }

  private struct RGB {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
  }

  private static func lightenedRGB(red: CGFloat, green: CGFloat, blue: CGFloat) -> RGB {
    let low = min(red, green, blue)
    let high = max(red, green, blue)
    let lightness = (high + low) / 2
    guard lightness < 0.6 else { return RGB(red: red, green: green, blue: blue) }
    let target = 0.6 + (0.6 - lightness) * 0.55
    let chroma = high - low
    guard chroma > 0 else { return RGB(red: target, green: target, blue: target) }
    let saturation = chroma / (1 - abs(2 * lightness - 1))
    let newChroma = (1 - abs(2 * target - 1)) * saturation
    let minimum = target - newChroma / 2
    func channel(_ original: CGFloat) -> CGFloat {
      min(1, max(0, minimum + (original - low) / chroma * newChroma))
    }
    return RGB(red: channel(red), green: channel(green), blue: channel(blue))
  }

  static func renderHex(_ hex: String) -> String {
    let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    let canonical = trimmed.hasPrefix("#") ? trimmed : "#" + trimmed
    let converted = convert(canonical)
    if AnnotationSerializer.colorFromHex(converted) != nil { return converted }
    return convert("#FF0000")
  }

  static func annotationColor(_ hex: String) -> UIColor {
    AnnotationSerializer.colorFromHex(renderHex(hex)) ?? lighten(.red)
  }
}
