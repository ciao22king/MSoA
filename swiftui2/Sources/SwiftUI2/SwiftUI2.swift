import AppKit
import CoreGraphics

/// A view tree node. Every node knows how to measure itself and how to draw
/// itself into a CGContext.
protocol View {
  func render(_ ctx: CGContext, in rect: CGRect)
  func intrinsicSize(that fits: CGSize) -> CGSize
  var alignmentGuide: CGFloat { get }
}

extension View {
  /// The preferred width of a child within its parent. The parent proposes,
  /// the child answers.
  func sizeThatFits(_ proposal: CGSize) -> CGSize { intrinsicSize(that: proposal) }
}

/// A stack that lays its children in a single direction. The engine lays out
/// two passes: first vertical proposals, then a horizontal one inside the
/// chosen height. The size is constrained only by the parent; there is no
/// Auto Layout constraint.

/// Text is the leaf most UI code wants to draw: it knows its font and color.
final class Text: View {
  let raw: String
  var font: NSFont = NSFont.systemFont(ofSize: 14)
  var color: NSColor = NSColor.labelColor
  var alignment: VerticalAlignment = .center
  var spacing: CGFloat = 4

  init(_ text: String) {
    self.raw = text
  }

  func render(_ ctx: CGContext, in rect: CGRect) {
    let str = raw as NSString
    let attr = [NSAttributedString.Key.font: font, NSAttributedString.Key.foregroundColor: color]
    let drawRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    let rects = str.boundingRect(with: CGSize(width: rect.width, height: rect.height), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attr, context: nil)
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.setShouldAntialias(true)
    ctx.setFillColor(color.cgColor)
    ctx.setFont(font)
    ctx.draw(attributedString: NSAttributedString(string: str, attributes: attr),
             in: CGRect(x: drawRect.minX, y: drawRect.minY + (drawRect.height - rects.height) / 2, width: drawRect.width, height: rects.height))
    ctx.restoreGState()
  }

  func intrinsicSize(that fits: CGSize) -> CGSize {
    let suggested = CGSize(width: fits.width > 0 ? fits.width : 1000, height: fits.height > 0 ? fits.height : 100)
    let rect = raw.boundingRect(with: suggested, options: [.usesLineFragmentOrigin], attributes: [.font: font], context: nil)
    return CGSize(width: ceil(rect.width) + spacing, height: ceil(rect.height))
  }
}

/// Vertical / horizontal stretcher that takes the space a parent offers.
final class Spacer: View {
  func render(_ ctx: CGContext, in rect: CGRect) { }
  func intrinsicSize(that fits: CGSize) -> CGSize { return fits }
}

protocol VerticalAlignment { var alignmentGuide: CGFloat { get } }
extension VerticalAlignment {
  var alignmentGuide: CGFloat { 0 }
}
enum Center: VerticalAlignment {}

var _previewColor: NSColor { NSColor(patternList: [NSColor.red, NSColor.blue, NSColor.green, NSColor.orange, NSColor.purple]).first ?? NSColor(red: 1, green: 1, blue: 1, alpha: 1) }

/// A container with a fixed frame and a background color.
final class Frame: View {
  let children: [View]
  let frame: CGSize

  init(frame: CGSize, children: [View]) {
    self.frame = frame
    self.children = children
  }

  func render(_ ctx: CGContext, in rect: CGRect) {
    ctx.saveGState()
    ctx.setFillColor(NSColor.gray.cgColor)
    ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height))
    for child in children {
      let cRect = CGRect(origin: CGPoint(x: rect.minX + 12, y: rect.minY + 12), size: CGSize(width: rect.width - 24, height: rect.height - 24))
      child.render(ctx, in: cRect)
    }
    ctx.restoreGState()
  }

  func intrinsicSize(that fits: CGSize) -> CGSize {
    if frame.width > 0 || frame.height > 0 { return CGSize(width: frame.width > 0 ? frame.width : fits.width, height: frame.height > 0 ? frame.height : fits.height) }
    var w = 0.0, h = 0.0
    for child in children { let sz = child.sizeThatFits(fits); w = max(w, sz.width); h = max(h, sz.height) }
    return CGSize(width: w, height: h)
  }
}
