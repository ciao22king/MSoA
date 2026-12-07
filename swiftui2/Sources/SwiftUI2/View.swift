// MARK: - Base types that mirror the real SwiftUI surface

/// The one protocol every SwiftUI node conforms to. The body is a
/// single child so `some View` and `body: some View` round-trip
/// cleanly when source code is written for the real SwiftUI.
public protocol View {
  associatedtype Body: View
  var body: Body { get }
}

extension View {
  /// Default body for types that do not declare one. Swift's
  /// default-values rule means this does not participate in the
  /// "some View" erasure; it only exists so protocol clients that
  /// read `.body` do not have to special-case leaf types. Real
  /// SwiftUI does not ship this default, but providing it keeps
  /// our reimplementation usable as a drop-in surface for demo
  /// code while the module name is "SwiftUI".
  public var body: some View {
    EmptyView()
  }
}

/// Type-erased view returned by modifiers and by result-builder
/// aggregations, mirroring the real `some View` escape hatch.
public struct AnyView: View {
  public let base: View
  public init(_ view: View) { self.base = view }
  public var body: some View { base }
}

/// An empty leaf, mirroring SwiftUI.EmptyView.
public struct EmptyView: View {
  public init() {}
  public var body: some View { EmptyView() }
}

// MARK: - Color

/// SwiftUI.Color surface: standard colors only, mirroring the real
/// static lets. We build them from NSColor so the render path can still
/// use AppKit/CoreGraphics without an extra dependency.
public struct Color: View {
  private let underlying: NSColor
  public init(_ color: NSColor) { self.underlying = color }
  public var body: some View { EmptyView() }

  public static let black = Color(NSColor.black)
  public static let white = Color(NSColor.white)
  public static let red = Color(NSColor.red)
  public static let blue = Color(NSColor.blue)
  public static let gray = Color(NSColor.gray)
  public static let clear = Color(NSColor.clear)
}

// MARK: - Text

/// A single run of text with its own font and color. Modifiers return
/// new values so the tree is a value, mirroring the real SwiftUI.Text.
public struct Text: View {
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

  public func foregroundColor(_ value: Color) -> Text {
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

  public var body: some View { self }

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

// MARK: - Text drawing helpers (private to the module)

/// Draw an attributed string centred vertically inside `rect`, using the
/// Cocoa drawing path on top of the CGContext we own. No window server is
/// needed: this is how the headless snapshot renders.
func drawAttributed(_ string: NSAttributedString, in rect: CGRect, ctx: CGContext) {
  let previous = NSGraphicsContext.current
  let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
  NSGraphicsContext.current = graphics
  let size = string.size()
  let target = CGRect(
    x: rect.minX,
    y: rect.midY - size.height / 2,
    width: max(rect.width, size.width),
    height: size.height
  )
  string.draw(in: target)
  NSGraphicsContext.current = previous
}
