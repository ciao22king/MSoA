import AppKit
import CoreGraphics

/// Concrete text view usable as `Text("...")` in SwiftUI code. This is the
/// same type name and surface the real SwiftUI.Text presents to consumers
/// of the module.
public struct Text: SwiftUI.View {
  public let string: String
  private var textFont: NSFont
  private var textColor: NSColor

  public init(_ string: String) {
    self.string = string
    self.textFont = NSFont.systemFont(ofSize: 14)
    self.textColor = NSColor.black
  }

  public func font(_ value: SwiftUI.Font) -> Text {
    var copy = self
    copy.textFont = value.nsFont
    return copy
  }

  public func foregroundColor(_ value: SwiftUI.Color) -> Text {
    var copy = self
    copy.textColor = value.underlying
    return copy
  }

  private func attributed() -> NSAttributedString {
    NSAttributedString(string: string, attributes: [
      .font: textFont,
      .foregroundColor: textColor,
    ])
  }

  public var body: some SwiftUI.View { self }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    let size = measureAttributed(attributed())
    let width = fits.width > 0 ? min(size.width, fits.width) : size.width
    let height = fits.height > 0 ? min(size.height, fits.height) : size.height
    return CGSize(width: width, height: height)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    drawAttributed(attributed(), in: rect, ctx: ctx)
  }

  private func measureAttributed(_ string: NSAttributedString) -> CGSize {
    let size = string.size()
    return CGSize(width: ceil(size.width), height: ceil(size.height))
  }
}
