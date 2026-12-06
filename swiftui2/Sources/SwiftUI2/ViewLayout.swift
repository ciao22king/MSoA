import AppKit
import CoreGraphics

/// Lays out a view tree ergodically. Pass 1 proposes a size to every leaf
/// from the top; pass 2 the parent consumes the layout from the bottom and
/// adjusts children centers in a stack.
protocol LayoutPrimitive {
  func layout(_ proposal: CGSize, cached: inout CGSize) -> CGSize
  func render(_ ctx: CGContext, in rect: CGRect)
}

extension View {
  func layout(_ proposal: CGSize, cached: inout CGSize) -> CGSize {
    cached = sizeThatFits(proposal)
    return cached
  }
}

/// Engine entry point: given a tree root and a proposed size, run the two
/// passes and draw the chosen size.
func layoutTree(_ root: View, proposal: CGSize) -> CGSize {
  var cached = CGSize.zero
  let size = root.layout(proposal, cached: &cached)
  return size
}

/// Center a child inside the frame the parent gives it, and return the rect
/// actually used for it so a caller can render into that exact rect.
func centerInRect(_ childView: View, proposal: CGSize, in frame: CGSize) -> CGRect {
  let childSize = childView.sizeThatFits(proposal)
  let childRect = CGRect(origin: CGPoint(x: (frame.width - childSize.width) / 2, y: (frame.height - childSize.height) / 2), size: childSize)
  return childRect
}

/// Render a tree by doing a buffered render of each leaf into the fixed frame.
func renderTree(_ tree: View, in rect: CGRect, ctx: CGContext) {
  tree.render(ctx, in: rect)
}
