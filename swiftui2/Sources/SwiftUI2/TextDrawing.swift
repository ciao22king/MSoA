import AppKit
import CoreGraphics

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

/// Measured size of a single-line run of text, rounded up to whole points.
func measureAttributed(_ string: NSAttributedString) -> CGSize {
  let size = string.size()
  return CGSize(width: ceil(size.width), height: ceil(size.height))
}
