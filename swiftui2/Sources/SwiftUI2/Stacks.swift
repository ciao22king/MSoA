import CoreGraphics

/// Vertical stack, laid out the way SwiftUI's is: children proposed the
/// container width, answered in their own height, then centred by alignment.
public struct VStack<Content: View>: View {
  let alignment: HorizontalAlignment
  let spacing: CGFloat?
  let content: Content

  public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
    self.alignment = alignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: Never {
    fatalError("VStack lays its content out itself")
  }

  var gap: CGFloat {
    return spacing ?? 8
  }

  var items: [AnyView] {
    return children(of: content)
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    var count = 0
    for child in items {
      let size = child._size(fitting: CGSize(width: proposal.width, height: CGFloat.greatestFiniteMagnitude))
      width = max(width, size.width)
      height += size.height
      count += 1
    }
    if count > 1 {
      height += gap * CGFloat(count - 1)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in items {
      let size = child._size(fitting: rect.size)
      var x = rect.minX
      if alignment == HorizontalAlignment.center {
        x = rect.midX - size.width / 2
      } else if alignment == HorizontalAlignment.trailing {
        x = rect.maxX - size.width
      }
      let frame = CGRect(x: x, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height + gap
    }
  }
}

/// Horizontal stack.
public struct HStack<Content: View>: View {
  let alignment: VerticalAlignment
  let spacing: CGFloat?
  let content: Content

  public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
    self.alignment = alignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: Never {
    fatalError("HStack lays its content out itself")
  }

  var gap: CGFloat {
    return spacing ?? 8
  }

  var items: [AnyView] {
    return children(of: content)
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var width: CGFloat = 0
    var height: CGFloat = 0
    var count = 0
    for child in items {
      let size = child._size(fitting: CGSize(width: CGFloat.greatestFiniteMagnitude, height: proposal.height))
      width += size.width
      height = max(height, size.height)
      count += 1
    }
    if count > 1 {
      width += gap * CGFloat(count - 1)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.minX
    for child in items {
      let size = child._size(fitting: rect.size)
      var y = rect.minY
      if alignment == VerticalAlignment.center {
        y = rect.midY - size.height / 2
      } else if alignment == VerticalAlignment.bottom {
        y = rect.maxY - size.height
      }
      let frame = CGRect(x: cursor, y: y, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor += size.width + gap
    }
  }
}

/// Stacked views that overlap, aligned by a full Alignment.
public struct ZStack<Content: View>: View {
  let alignment: Alignment
  let content: Content

  public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) {
    self.alignment = alignment
    self.content = content()
  }

  public var body: Never {
    fatalError("ZStack lays its content out itself")
  }

  var items: [AnyView] {
    return children(of: content)
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var size = CGSize.zero
    for child in items {
      let childSize = child._size(fitting: proposal)
      size.width = max(size.width, childSize.width)
      size.height = max(size.height, childSize.height)
    }
    return size
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    for child in items {
      child._paint(into: ctx, in: rect)
    }
  }
}
