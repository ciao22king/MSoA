import CoreGraphics

/// The modifiers this module implements, each a view of its own, the way
/// SwiftUI wraps them in ModifiedContent. They are public because a modifier
/// has to be usable from outside the module; their names are this module's
/// own, the modifier methods are SwiftUI's.

public struct Padded<Content: View>: View {
  let content: Content
  let edges: Edge.Set
  let length: CGFloat

  public var body: Never {
    fatalError("Padded lays its content out itself")
  }

  var horizontal: CGFloat {
    var value: CGFloat = 0
    if edges.contains(Edge.Set.leading) { value += length }
    if edges.contains(Edge.Set.trailing) { value += length }
    return value
  }

  var vertical: CGFloat {
    var value: CGFloat = 0
    if edges.contains(Edge.Set.top) { value += length }
    if edges.contains(Edge.Set.bottom) { value += length }
    return value
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    let inner = content._size(fitting: CGSize(width: max(0, proposal.width - horizontal), height: max(0, proposal.height - vertical)))
    return CGSize(width: inner.width + horizontal, height: inner.height + vertical)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    let left: CGFloat = edges.contains(Edge.Set.leading) ? length : 0
    let bottom: CGFloat = edges.contains(Edge.Set.bottom) ? length : 0
    let inner = CGRect(x: rect.minX + left, y: rect.minY + bottom, width: max(0, rect.width - horizontal), height: max(0, rect.height - vertical))
    content._paint(into: ctx, in: inner)
  }
}

public struct Framed<Content: View>: View {
  let content: Content
  let width: CGFloat?
  let height: CGFloat?

  public var body: Never {
    fatalError("Framed lays its content out itself")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    let inner = content._size(fitting: CGSize(width: width ?? proposal.width, height: height ?? proposal.height))
    return CGSize(width: width ?? inner.width, height: height ?? inner.height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    let inner = content._size(fitting: rect.size)
    let frame = CGRect(
      x: rect.midX - inner.width / 2,
      y: rect.midY - inner.height / 2,
      width: inner.width,
      height: inner.height
    )
    content._paint(into: ctx, in: frame)
  }
}

public struct Backgrounded<Content: View>: View {
  let content: Content
  let color: Color

  public var body: Never {
    fatalError("Backgrounded paints itself")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    return content._size(fitting: proposal)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    ctx.setFillColor(color.cgColor)
    ctx.fill(rect)
    content._paint(into: ctx, in: rect)
  }
}

public struct ForegroundColored<Content: View>: View {
  let content: Content
  let color: Color

  public var body: Never {
    fatalError("ForegroundColored paints itself")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    return content._size(fitting: proposal)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    withRenderState({ state in state.foregroundColor = color }) {
      content._paint(into: ctx, in: rect)
    }
  }
}

public struct FontStyled<Content: View>: View {
  let content: Content
  let font: Font

  public var body: Never {
    fatalError("FontStyled paints itself")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    return content._size(fitting: proposal)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    withRenderState({ state in state.font = font }) {
      content._paint(into: ctx, in: rect)
    }
  }
}

/// The modifier methods, with SwiftUI's names and defaults.
public extension View {
  func padding(_ length: CGFloat = 16) -> Padded<Self> {
    return Padded(content: self, edges: Edge.Set.all, length: length)
  }

  func padding(_ edges: Edge.Set, _ length: CGFloat = 16) -> Padded<Self> {
    return Padded(content: self, edges: edges, length: length)
  }

  func frame(width: CGFloat? = nil, height: CGFloat? = nil) -> Framed<Self> {
    return Framed(content: self, width: width, height: height)
  }

  func background(_ color: Color) -> Backgrounded<Self> {
    return Backgrounded(content: self, color: color)
  }

  func foregroundColor(_ color: Color) -> ForegroundColored<Self> {
    return ForegroundColored(content: self, color: color)
  }

  func font(_ font: Font) -> FontStyled<Self> {
    return FontStyled(content: self, font: font)
  }
}
