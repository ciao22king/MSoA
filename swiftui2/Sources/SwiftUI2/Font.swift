import AppKit
import CoreGraphics

/// A font, constructed the way SwiftUI constructs one.
public struct Font: Hashable {
  public enum Weight: Hashable {
    case ultraLight
    case thin
    case light
    case regular
    case medium
    case semibold
    case bold
    case heavy
    case black

    var nsWeight: NSFont.Weight {
      switch self {
      case .ultraLight: return NSFont.Weight.ultraLight
      case .thin: return NSFont.Weight.thin
      case .light: return NSFont.Weight.light
      case .regular: return NSFont.Weight.regular
      case .medium: return NSFont.Weight.medium
      case .semibold: return NSFont.Weight.semibold
      case .bold: return NSFont.Weight.bold
      case .heavy: return NSFont.Weight.heavy
      case .black: return NSFont.Weight.black
      }
    }
  }

  public enum Design: Hashable {
    case `default`
    case serif
    case rounded
    case monospaced
  }

  public let size: CGFloat
  public let weight: Weight
  public let design: Design

  public init(size: CGFloat, weight: Weight = .regular, design: Design = .default) {
    self.size = size
    self.weight = weight
    self.design = design
  }

  public static func system(size: CGFloat, weight: Weight = .regular) -> Font {
    return Font(size: size, weight: weight)
  }

  public static func system(_ size: CGFloat, weight: Weight = .regular) -> Font {
    return Font(size: size, weight: weight)
  }

  public var nsFont: NSFont {
    return NSFont.systemFont(ofSize: size, weight: weight.nsWeight)
  }

  public static let largeTitle = Font(size: 26)
  public static let title = Font(size: 22)
  public static let headline = Font(size: 17, weight: .semibold)
  public static let body = Font(size: 13)
  public static let callout = Font(size: 12)
  public static let subheadline = Font(size: 11)
  public static let footnote = Font(size: 10)
  public static let caption = Font(size: 10)
  public static let caption2 = Font(size: 9)
}
