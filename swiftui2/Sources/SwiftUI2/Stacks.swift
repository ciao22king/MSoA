import AppKit
import CoreGraphics

/// Children are laid out top to bottom, centred on the cross axis, with
/// `spacing` between rows. The stack reports the union of what its children
/// want; it never stretches them.
public struct VStack: View {
  public let spacing: CGFloat
  private let children: [View]

  public init(spacing: CGFloat = 8, @ViewBuilder content: () -> [View]) {
    self.spacing = spacing
    self.children = content()
  }

  public var body: [View] {
    return children
  }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    var width: CGFloat = 0
    var height: CGFloat = 0
    for child in children {
      let size = child.intrinsicSize(that: fits)
      width = max(width, size.width)
      height += size.height
    }
    if children.count > 1 {
      height += spacing * CGFloat(children.count - 1)
    }
    return CGSize(width: width, height: height)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    let total = intrinsicSize(that: rect.size)
    var y = rect.midY + total.height / 2
    for child in children {
      let size = child.intrinsicSize(that: rect.size)
      y -= size.height
      let childRect = CGRect(
        x: rect.midX - size.width / 2,
        y: y,
        width: size.width,
        height: size.height
      )
      child.render(ctx, in: childRect)
      y -= spacing
    }
  }
}

/// Children are laid out left to right, centred on the cross axis.
public struct HStack: View {
  public let spacing: CGFloat
  private let children: [View]

  public init(spacing: CGFloat = 8, @ViewBuilder content: () -> [View]) {
    self.spacing = spacing
    self.children = content()
  }

  public var body: [View] {
    return children
  }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    var width: CGFloat = 0
    var height: CGFloat = 0
    for child in children {
      let size = child.intrinsicSize(that: fits)
      width += size.width
      height = max(height, size.height)
    }
    if children.count > 1 {
      width += spacing * CGFloat(children.count - 1)
    }
    return CGSize(width: width, height: height)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    let total = intrinsicSize(that: rect.size)
    var x = rect.midX - total.width / 2
    for child in children {
      let size = child.intrinsicSize(that: rect.size)
      let childRect = CGRect(
        x: x,
        y: rect.midY - size.height / 2,
        width: size.width,
        height: size.height
      )
      child.render(ctx, in: childRect)
      x += size.width + spacing
    }
  }
}

/// Lays a fixed number of rows out as a vertical stack. The index is handed
/// to the closure so the caller can build each row.
public struct ForEach: View {
  private let range: Range<Int>
  private let content: (Int) -> View
  private let spacing: CGFloat

  public init(_ range: Range<Int>, spacing: CGFloat = 6, content: @escaping (Int) -> View) {
    self.range = range
    self.content = content
    self.spacing = spacing
  }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    var width: CGFloat = 0
    var height: CGFloat = 0
    var count = 0
    for index in range {
      let size = content(index).intrinsicSize(that: fits)
      width = max(width, size.width)
      height += size.height
      count += 1
    }
    if count > 1 {
      height += spacing * CGFloat(count - 1)
    }
    return CGSize(width: width, height: height)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    let total = intrinsicSize(that: rect.size)
    var y = rect.midY + total.height / 2
    for index in range {
      let view = content(index)
      let size = view.intrinsicSize(that: rect.size)
      y -= size.height
      let childRect = CGRect(
        x: rect.midX - size.width / 2,
        y: y,
        width: size.width,
        height: size.height
      )
      view.render(ctx, in: childRect)
      y -= spacing
    }
  }
}
