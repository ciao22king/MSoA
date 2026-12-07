import AppKit
import CoreGraphics

/// Text, with the initialisers and the modifiers SwiftUI gives it.
public struct Text: View {
  let string: String
  let font: Font?
  let foregroundColor: Color?

  public init(_ string: String) {
    self.string = string
    self.font = nil
    self.foregroundColor = nil
  }

  public init<S: StringProtocol>(_ string: S) {
    self.init(String(string))
  }

  init(string: String, font: Font?, foregroundColor: Color?) {
    self.string = string
    self.font = font
    self.foregroundColor = foregroundColor
  }

  public var body: Never {
    fatalError("Text is a primitive and has no body")
  }

  /// The font actually used: the one set on this Text, else the one in the
  /// environment.
  var resolvedFont: Font {
    return font ?? renderState.font
  }

  var resolvedColor: Color {
    return foregroundColor ?? renderState.foregroundColor
  }

  public func font(_ font: Font) -> Text {
    return Text(string: string, font: font, foregroundColor: foregroundColor)
  }

  public func foregroundColor(_ color: Color) -> Text {
    return Text(string: string, font: font, foregroundColor: color)
  }

  public func fontWeight(_ weight: Font.Weight) -> Text {
    return Text(string: string, font: Font(size: resolvedFont.size, weight: weight), foregroundColor: foregroundColor)
  }

  public func fontDesign(_ design: Font.Design) -> Text {
    return self
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    return textSize(string, font: resolvedFont)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    paintText(string, into: ctx, at: CGPoint(x: rect.minX, y: rect.minY), font: resolvedFont, color: resolvedColor)
  }
}
