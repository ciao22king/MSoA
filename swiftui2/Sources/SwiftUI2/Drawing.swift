import AppKit
import CoreGraphics

/// The drawing environment real SwiftUI carries in its environment: the font
/// and the foreground colour a primitive uses when nothing more specific is
/// set for it. Ours is a plain stack, pushed by modifiers while they paint.
struct RenderState {
  var font: Font = Font.system(size: 13)
  var foregroundColor: Color = Color.black
}

var renderState = RenderState()

func withRenderState<Result>(_ change: (inout RenderState) -> Void, _ body: () -> Result) -> Result {
  let saved = renderState
  change(&renderState)
  defer { renderState = saved }
  return body()
}

func attributedText(_ string: String, font: Font, color: Color) -> NSAttributedString {
  return NSAttributedString(string: string, attributes: [
    NSAttributedString.Key.font: font.nsFont,
    NSAttributedString.Key.foregroundColor: color.nsColor,
  ])
}

func textSize(_ string: String, font: Font) -> CGSize {
  let measured = attributedText(string, font: font, color: Color.black).size()
  return CGSize(width: ceil(measured.width) + 1, height: ceil(measured.height) + 1)
}

func paintText(_ string: String, into ctx: CGContext, at point: CGPoint, font: Font, color: Color) {
  let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = graphics
  attributedText(string, font: font, color: color).draw(at: point)
  NSGraphicsContext.restoreGraphicsState()
}
