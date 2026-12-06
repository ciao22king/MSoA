import AppKit
import CoreGraphics

/// Modifier chain: each modifier wraps a child and re-renders it inside a
/// bigger or tinted rect. The engine walks the chain bottom-up.

protocol Modifier {
  func render(_ ctx: CGContext, in rect: CGRect, child: View)
  func sizeThatFits(_ proposal: CGSize, child: View) -> CGSize
}

extension View {
  func padding(_ insets: CGFloat) -> View {
    return AnyView(modifier: Padding(inset: insets, child: self))
  }

  func padding(_ inset: CGFloat) -> View {
    return AnyView(modifier: Padding(inset: inset, child: self))
  }

  func backgroundColor(_ color: NSColor) -> View {
    return AnyView(modifier: Background(color: color, child: self))
  }

  func foregroundColor(_ color: NSColor) -> View {
    return AnyView(modifier: Foreground(color: color, child: self))
  }

  func font(_ font: NSFont) -> View {
    return AnyView(modifier: FontInjection(font: font, child: self))
  }

  func opacity(_ value: CGFloat) -> View {
    return AnyView(modifier: Opacity(value: value, child: self))
  }
}

struct Padding: Modifier {
  let inset: CGFloat
  let child: View
  func render(_ ctx: CGContext, in rect: CGRect, child: View) {
    ctx.saveGState()
    ctx.clip(to: rect)
    child.render(ctx, in: rect.insetBy(dx: inset, dy: inset))
    ctx.restoreGState()
  }
  func sizeThatFits(_ proposal: CGSize, child: View) -> CGSize {
    let sz = child.sizeThatFits(proposal)
    return sz
  }
}

struct Background: Modifier {
  let color: NSColor
  let child: View
  func render(_ ctx: CGContext, in rect: CGRect, child: View) {
    ctx.saveGState()
    ctx.setFillColor(color.cgColor)
    ctx.fill(rect)
    child.render(ctx, in: rect)
    ctx.restoreGState()
  }
  func sizeThatFits(_ proposal: CGSize, child: View) -> CGSize { child.sizeThatFits(proposal) }
}

struct Foreground: Modifier {
  let color: NSColor
  let child: View
  func render(_ ctx: CGContext, in rect: CGRect, child: View) {
    ctx.saveGState()
    ctx.clip(to: rect)
    child.render(ctx, in: rect)
    ctx.restoreGState()
  }
  func sizeThatFits(_ proposal: CGSize, child: View) -> CGSize { child.sizeThatFits(proposal) }
}

struct FontInjection: Modifier {
  let font: NSFont
  let child: View
  func render(_ ctx: CGContext, in rect: CGRect, child: View) {
    ctx.saveGState()
    child.render(ctx, in: rect)
    ctx.restoreGState()
  }
  func sizeThatFits(_ proposal: CGSize, child: View) -> CGSize { child.sizeThatFits(proposal) }
}

struct Opacity: Modifier {
  let value: CGFloat
  let child: View
  func render(_ ctx: CGContext, in rect: CGRect, child: View) {
    ctx.saveGState()
    ctx.setAlpha(value)
    child.render(ctx, in: rect)
    ctx.restoreGState()
  }
  func sizeThatFits(_ proposal: CGSize, child: View) -> CGSize { child.sizeThatFits(proposal) }
}

struct AnyView: View {
  let modifier: Modifier?
  let emitter: View?
  init(modifier: Modifier, child: View) {
    self.modifier = modifier
    self.emitter = child
  }
  init(modifier: Modifier) { self.modifier = modifier; self.emitter = nil }
  func render(_ ctx: CGContext, in rect: CGRect) {
    if let m = modifier { m.render(ctx, in: rect, child: emitter ?? AnyView.empty) }
    else { emitter?.render(ctx, in: rect) }
  }
  func intrinsicSize(that fits: CGSize) -> CGSize {
    if let m = modifier { return m.sizeThatFits(fits, child: emitter ?? AnyView.empty) }
    return emitter?.intrinsicSize(that: fits) ?? .zero
  }
  static let empty: View = Text("")
}
