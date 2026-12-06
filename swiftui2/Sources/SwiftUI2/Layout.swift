import AppKit
import CoreGraphics

/// Fixed-size frame around a child. A nil width or height means "use what the
/// child wants", which is what `frame(width: 120)` means in the source-level
/// API this mirrors.
struct FrameView: View {
  let child: View
  let fixedWidth: CGFloat?
  let fixedHeight: CGFloat?

  func intrinsicSize(that fits: CGSize) -> CGSize {
    let inner = child.intrinsicSize(that: fits)
    return CGSize(width: fixedWidth ?? inner.width, height: fixedHeight ?? inner.height)
  }

  func render(_ ctx: CGContext, in rect: CGRect) {
    child.render(ctx, in: rect)
  }
}

/// Adds an inset around a child and grows the child's measured size by it.
struct PaddingView: View {
  let child: View
  let inset: CGFloat

  func intrinsicSize(that fits: CGSize) -> CGSize {
    let proposal = CGSize(
      width: fits.width > 0 ? max(0, fits.width - 2 * inset) : 0,
      height: fits.height > 0 ? max(0, fits.height - 2 * inset) : 0
    )
    let inner = child.intrinsicSize(that: proposal)
    return CGSize(width: inner.width + 2 * inset, height: inner.height + 2 * inset)
  }

  func render(_ ctx: CGContext, in rect: CGRect) {
    child.render(ctx, in: rect.insetBy(dx: inset, dy: inset))
  }
}

/// Fills the child's rect with a colour first, then draws the child.
struct BackgroundView: View {
  let child: View
  let color: NSColor

  func intrinsicSize(that fits: CGSize) -> CGSize {
    return child.intrinsicSize(that: fits)
  }

  func render(_ ctx: CGContext, in rect: CGRect) {
    ctx.saveGState()
    ctx.setFillColor(color.cgColor)
    ctx.fill(rect)
    ctx.restoreGState()
    child.render(ctx, in: rect)
  }
}

public extension View {
  func padding(_ inset: CGFloat) -> AnyView {
    return AnyView(PaddingView(child: self, inset: inset))
  }

  func frame(width: CGFloat? = nil, height: CGFloat? = nil) -> AnyView {
    return AnyView(FrameView(child: self, fixedWidth: width, fixedHeight: height))
  }

  func background(_ color: NSColor) -> AnyView {
    return AnyView(BackgroundView(child: self, color: color))
  }
}
