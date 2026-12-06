import AppKit
import CoreGraphics

/// View is the single protocol every SwiftUI2 node conforms to. It is a
/// double-pass layout protocol: a parent proposes a size, a child answers
/// with its desired size, then the parent assigns a concrete rect and asks
/// the child to render into it.

protocol View {
  func render(_ ctx: CGContext, in rect: CGRect)
  func intrinsicSize(that fits: CGSize) -> CGSize
  var alignmentGuide: CGFloat { get }
}

extension View {
  /// The preferred size of a child within its parent. The parent proposes,
  /// the child answers.
  func sizeThatFits(_ proposal: CGSize) -> CGSize { intrinsicSize(that: proposal) }
}

/// A container that assigns its single child a fixed frame and optionally
/// paints a background color behind it.
final class Frame: View {
  let children: [View]
  let frame: CGSize
  let background: NSColor?
  init(width: CGFloat, height: CGFloat, background: NSColor? = nil, @ViewBuilder content: () -> [View]) {
    self.frame = CGSize(width: width, height: height)
    self.background = background
    self.children = content()
  }
  func render(_ ctx: CGContext, in rect: CGRect) {
    let r = CGRect(origin: rect.origin, size: frame)
    if let bg = background {
      ctx.saveGState()
      ctx.setFillColor(bg.cgColor)
      ctx.fill(r)
      ctx.restoreGState()
    }
    children.forEach { $0.render(ctx, in: r) }
  }
  func intrinsicSize(that fits: CGSize) -> CGSize { return frame }
  var alignmentGuide: CGFloat { return 0 }
}

/// Spacer is a stretcher: it reports the full proposed size as its intrinsic
/// size and renders nothing. A parent that fills available space can use it
/// as a flexible child.
final class Spacer: View {
  func render(_ ctx: CGContext, in rect: CGRect) { }
  func intrinsicSize(that fits: CGSize) -> CGSize { return fits }
  var alignmentGuide: CGFloat { return 0 }
}

/// Text is the leaf most UI code wants to draw: it knows its font and color.
final class Text: View {
  let raw: String
  var font: NSFont = NSFont.systemFont(ofSize: 14)
  var color: NSColor = NSColor.labelColor
  var alignment: VerticalAlignment = Center()
  var spacing: CGFloat = 4

  init(_ text: String) {
    self.raw = text
  }

  func render(_ ctx: CGContext, in rect: CGRect) {
    ctx.saveGState()
    let textColor = color.cgColor
    ctx.setFillColor(textColor)
    let nsText = raw as NSString
    let font = self.font
    let attributes = [NSAttributedString.Key.font: font]
    let textSize = nsText.size(withAttributes: attributes)
    let drawX = rect.minX + max(0, (rect.width - textSize.width) / 2)
    let drawY = rect.minY + max(0, (rect.height - textSize.height) / 2)
    let drawPoint = NSPoint(x: drawX, y: drawY + textSize.height)
    nsText.draw(at: drawPoint, withAttributes: attributes)
    ctx.restoreGState()
  }

  func intrinsicSize(that fits: CGSize) -> CGSize {
    let nsText = raw as NSString
    let font = self.font
    let attributes = [NSAttributedString.Key.font: font]
    let size = nsText.size(withAttributes: attributes)
    let w = min(size.width, fits.width > 0 ? fits.width : size.width)
    let h = min(size.height, fits.height > 0 ? fits.height : size.height)
    let width = w > 0 ? w : size.width
    let height = h > 0 ? h : size.height
    return CGSize(width: width, height: height)
  }

  var alignmentGuide: CGFloat { return alignment.alignmentGuide }
}
