import AppKit
import CoreGraphics

/// A push button drawn by us: a rounded red rect with the title centred in
/// it. The action is stored but never invoked by the snapshot path; a host
/// that handles mouse events calls `perform()`.
public struct Button: View {
  public let title: String
  private let action: () -> Void

  public init(_ title: String, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }

  public func perform() {
    action()
  }

  private func attributed() -> NSAttributedString {
    return NSAttributedString(string: title, attributes: [
      .font: NSFont.systemFont(ofSize: 16),
      .foregroundColor: NSColor.white,
    ])
  }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    let size = measureAttributed(attributed())
    return CGSize(width: size.width + 24, height: size.height + 12)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    ctx.saveGState()
    ctx.setFillColor(NSColor(red: 0.85, green: 0.35, blue: 0.35, alpha: 1.0).cgColor)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()
    drawAttributed(attributed(), in: rect, ctx: ctx)
  }
}
