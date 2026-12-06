import AppKit
import CoreGraphics

/// A run of text with its own font and colour. Modifiers are value
/// returning: `Text("a").font(f)` is a new `Text`, nothing is mutated in
/// place, so a tree is just a value.
public struct Text: View {
  public let string: String
  private var textFont: NSFont
  private var textColor: NSColor

  public init(_ string: String) {
    self.string = string
    self.textFont = NSFont.systemFont(ofSize: 14)
    self.textColor = NSColor.black
  }

  public func font(_ value: NSFont) -> Text {
    var copy = self
    copy.textFont = value
    return copy
  }

  public func foregroundColor(_ value: NSColor) -> Text {
    var copy = self
    copy.textColor = value
    return copy
  }

  private func attributed() -> NSAttributedString {
    return NSAttributedString(string: string, attributes: [
      .font: textFont,
      .foregroundColor: textColor,
    ])
  }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    let size = measureAttributed(attributed())
    let width = fits.width > 0 ? min(size.width, fits.width) : size.width
    let height = fits.height > 0 ? min(size.height, fits.height) : size.height
    return CGSize(width: width, height: height)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    drawAttributed(attributed(), in: rect, ctx: ctx)
  }
}
