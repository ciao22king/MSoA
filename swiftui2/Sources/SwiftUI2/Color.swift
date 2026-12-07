import AppKit
import CoreGraphics

/// A colour, named and constructed the way SwiftUI names and constructs one.
public struct Color: Hashable {
  public let red: Double
  public let green: Double
  public let blue: Double
  public let opacity: Double

  public init(red: Double, green: Double, blue: Double, opacity: Double = 1.0) {
    self.red = red
    self.green = green
    self.blue = blue
    self.opacity = opacity
  }

  public init(white: Double, opacity: Double = 1.0) {
    self.init(red: white, green: white, blue: white, opacity: opacity)
  }

  public var nsColor: NSColor {
    return NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(opacity))
  }

  public var cgColor: CGColor {
    return nsColor.cgColor
  }

  public static let clear = Color(red: 0, green: 0, blue: 0, opacity: 0)
  public static let black = Color(red: 0, green: 0, blue: 0)
  public static let white = Color(red: 1, green: 1, blue: 1)
  public static let gray = Color(red: 0.5, green: 0.5, blue: 0.5)
  public static let red = Color(red: 1, green: 0, blue: 0)
  public static let green = Color(red: 0, green: 0.6, blue: 0)
  public static let blue = Color(red: 0, green: 0.45, blue: 0.9)
  public static let orange = Color(red: 1, green: 0.55, blue: 0)
  public static let yellow = Color(red: 1, green: 0.85, blue: 0)
  public static let purple = Color(red: 0.5, green: 0.25, blue: 0.7)
  public static let pink = Color(red: 1, green: 0.4, blue: 0.6)
  public static let teal = Color(red: 0.2, green: 0.6, blue: 0.7)
  public static let indigo = Color(red: 0.3, green: 0.3, blue: 0.7)
  public static let mint = Color(red: 0.4, green: 0.85, blue: 0.7)
}
