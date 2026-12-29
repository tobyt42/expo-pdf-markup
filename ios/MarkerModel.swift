import UIKit

/// The host's independent marker set, exchanged in the same visible-page coordinates as annotations.
struct MarkerModel: Decodable, Equatable {
  let id: String
  let page: Int
  var point: AnnotationPoint
  let color: String
  let variant: String?
  let size: CGFloat?
  let icon: String?
  let text: String?
  let label: String?
  let opacity: CGFloat?
  let selected: Bool?
  let pressable: Bool?
  let movable: Bool?
  let accessibilityLabel: String?

  var diameter: CGFloat {
    size.flatMap { $0 > 0 && $0.isFinite ? $0 : nil } ?? 28
  }

  var alpha: CGFloat {
    min(max(opacity ?? 1, 0), 1)
  }

  var isInteractive: Bool {
    pressable == true || movable == true
  }

  private enum CodingKeys: String, CodingKey {
    case id, page, point, color, variant, size, icon, text, label, opacity
    case selected, pressable, movable, accessibilityLabel
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    page = try container.decode(Int.self, forKey: .page)
    point = try container.decode(AnnotationPoint.self, forKey: .point)
    color = try container.decode(String.self, forKey: .color)
    // Invalid optional values use the same defaults as omitted ones.
    variant = try? container.decode(String.self, forKey: .variant)
    size = try? container.decode(CGFloat.self, forKey: .size)
    icon = try? container.decode(String.self, forKey: .icon)
    text = try? container.decode(String.self, forKey: .text)
    label = try? container.decode(String.self, forKey: .label)
    opacity = try? container.decode(CGFloat.self, forKey: .opacity)
    selected = try? container.decode(Bool.self, forKey: .selected)
    pressable = try? container.decode(Bool.self, forKey: .pressable)
    movable = try? container.decode(Bool.self, forKey: .movable)
    accessibilityLabel = try? container.decode(String.self, forKey: .accessibilityLabel)
  }

  static func decodeSet(_ json: String?) -> [MarkerModel] {
    guard let data = json?.data(using: .utf8),
          let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          root["version"] as? Int == 1,
          let entries = root["markers"] as? [Any] else { return [] }
    let decoder = JSONDecoder()
    var result: [MarkerModel] = []
    var seen = Set<String>()
    // Decode entries independently so one malformed marker can't clear the rest of the set.
    for entry in entries.reversed() {
      guard let object = entry as? [String: Any],
            let data = try? JSONSerialization.data(withJSONObject: object),
            let marker = try? decoder.decode(MarkerModel.self, from: data),
            marker.page >= 0, !marker.id.isEmpty, !marker.color.isEmpty,
            marker.point.x.isFinite, marker.point.y.isFinite else { continue }
      guard seen.insert(marker.id).inserted else { continue }
      result.append(marker)
    }
    return Array(result.reversed())
  }
}
