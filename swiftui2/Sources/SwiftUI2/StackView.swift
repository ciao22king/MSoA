import AppKit
import CoreGraphics

/// Stack primitives. Each stack is a view whose layout is: given a proposed
/// size, ask every child how big it wants, then assign each child a subrect
/// inside the parent and draw them in order.

protocol StackLike {}

/// A vertical stack where each row is laid on its own line, from top to
/// bottom. The intersection of the child's height and the remaining height
/// is the effective height of that row.
protocol VStackPrimitive {
  func render(_ ctx: CGContext, in rect: CGRect, children: [View], alignmentGuide: CGFloat)
  func sizeThatFits(_ proposal: CGSize, children: [View])
}

struct VStack: View {
  let spacing: CGFloat
  let alignment: VerticalAlignment
  let children: [View]

  init(spacing: CGFloat = 8, alignment: VerticalAlignment = Center(), @ViewBuilder content: () -> [View]) {
    self.spacing = spacing
    self.alignment = alignment
    self.children = content()
  }

  func render(_ ctx: CGContext, in rect: CGRect) {
    VStackRender.shared.render(ctx, in: rect, children: children, alignmentGuide: alignment.alignmentGuide)
  }

  func intrinsicSize(that fits: CGSize) -> CGSize {
    let size = VStackRender.shared.sizeThatFits(fits, children: children)
    return size
  }
}

/// Horizontal stack behaves identically in x/y; the offered width is split
/// across children.

struct HStackRender {
  let spacing: CGFloat
  init(spacing: CGFloat) { self.spacing = spacing }
  static let shared: HStackRender = {
    var s = HStackRender(spacing: 8)
    return s
  }()
  func render(_ ctx: CGContext, in rect: CGRect, children: [View], alignmentGuide: CGFloat) {
    ctx.saveGState()
    let size = rect.size
    var x: CGFloat = rect.minX
    for child in children {
      let childSize = child.intrinsicSize(that: size)
      let childRect = CGRect(x: x, y: rect.minY, width: min(size.width, childSize.width), height: min(size.height, childSize.height))
      child.render(ctx, in: childRect)
      x = x + childSize.width + spacing
    }
    ctx.restoreGState()
  }
  func sizeThatFits(_ proposal: CGSize, children: [View]) -> CGSize {
    var totalWidth = 0.0
    var heightNeeded = 0.0
    for child in children {
      let needs = child.intrinsicSize(that: proposal)
      totalWidth += needs.width + spacing
      heightNeeded = max(heightNeeded, needs.height)
    }
    return CGSize(width: max(0, totalWidth - spacing), height: heightNeeded)
  }
}


struct HStack: View {
  let alignment: HorizontalAlignment
  let children: [View]

  init(spacing: CGFloat = 8, alignment: HorizontalAlignment = .center, @ViewBuilder content: () -> [View]) {
    self.spacing = spacing
    self.alignment = alignment
    self.children = content()
  }

  func render(_ ctx: CGContext, in rect: CGRect) {
    HStackRender.shared.render(ctx, in: rect, children: children, alignmentGuide: alignment.alignmentGuide)
  }

  func intrinsicSize(that fits: CGSize) -> CGSize {
    let size = HStackRender.shared.sizeThatFits(fits, children: children)
    return size
  }
}

protocol HorizontalAlignment { var alignmentGuide: CGFloat { get } }
extension HorizontalAlignment {
  var alignmentGuide: CGFloat { 0 }
  static let center = HCenter()
}
struct HCenter: HorizontalAlignment {
  var alignmentGuide: CGFloat { return 0 }
}
extension HorizontalAlignment { var alignmentGuide: CGFloat { 0 } }

struct VStackRender {
  static let shared = VStackRender()
  func render(_ ctx: CGContext, in rect: CGRect, children: [View], alignmentGuide: CGFloat) {
    ctx.saveGState()
    let size = rect.size
    var y = rect.minY
    for child in children {
      let childSize = child.intrinsicSize(that: size)
      let childRect = CGRect(x: rect.minX, y: y, width: min(size.width, childSize.width), height: min(size.height, childSize.height))
      child.render(ctx, in: childRect)
      y = y + childSize.height + spacing
    }
    ctx.restoreGState()
  }
  func sizeThatFits(_ proposal: CGSize, children: [View]) -> CGSize {
    var totalHeight = 0.0
    var widthNeeded = 0.0
    for child in children {
      let needs = child.intrinsicSize(that: proposal)
      widthNeeded = max(widthNeeded, needs.width)
      totalHeight += needs.height + spacing
    }
    return CGSize(width: widthNeeded, height: max(0, totalHeight - spacing))
  }
  let spacing: CGFloat
}

  static let shared: HStackRender = {
    var s = HStackRender(spacing: 8)
    return s
  }()
  func render(_ ctx: CGContext, in rect: CGRect, children: [View], alignmentGuide: CGFloat) {
    ctx.saveGState()
    let size = rect.size
    var x: CGFloat = rect.minX
    for child in children {
      let childSize = child.intrinsicSize(that: size)
      let childRect = CGRect(x: x, y: rect.minY, width: min(size.width, childSize.width), height: min(size.height, childSize.height))
      child.render(ctx, in: childRect)
      x = x + childSize.width + spacing
    }
    ctx.restoreGState()
  }
  func sizeThatFits(_ proposal: CGSize, children: [View]) -> CGSize {
    var totalWidth = 0.0
    var heightNeeded = 0.0
    for child in children {
      let needs = child.intrinsicSize(that: proposal)
      heightNeeded = max(heightNeeded, needs.height)
      totalWidth += needs.width + spacing
    }
    return CGSize(width: max(0, totalWidth - spacing), height: heightNeeded)
  }
  let spacing: CGFloat
}
