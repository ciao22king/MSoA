import CoreGraphics

// Tuple views: what a result builder produces for several children.
// One shape per arity, 2 through 10, as in SwiftUI.

public struct TupleView2<A: View, B: View>: View {
  let c0: A
  let c1: B

  public init(_ c0: A, _ c1: B) {
    self.c0 = c0
    self.c1 = c1
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView2: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}

public struct TupleView3<A: View, B: View, C: View>: View {
  let c0: A
  let c1: B
  let c2: C

  public init(_ c0: A, _ c1: B, _ c2: C) {
    self.c0 = c0
    self.c1 = c1
    self.c2 = c2
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1), AnyView(c2)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView3: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}

public struct TupleView4<A: View, B: View, C: View, D: View>: View {
  let c0: A
  let c1: B
  let c2: C
  let c3: D

  public init(_ c0: A, _ c1: B, _ c2: C, _ c3: D) {
    self.c0 = c0
    self.c1 = c1
    self.c2 = c2
    self.c3 = c3
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1), AnyView(c2), AnyView(c3)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView4: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}

public struct TupleView5<A: View, B: View, C: View, D: View, E: View>: View {
  let c0: A
  let c1: B
  let c2: C
  let c3: D
  let c4: E

  public init(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E) {
    self.c0 = c0
    self.c1 = c1
    self.c2 = c2
    self.c3 = c3
    self.c4 = c4
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1), AnyView(c2), AnyView(c3), AnyView(c4)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView5: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}

public struct TupleView6<A: View, B: View, C: View, D: View, E: View, F: View>: View {
  let c0: A
  let c1: B
  let c2: C
  let c3: D
  let c4: E
  let c5: F

  public init(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F) {
    self.c0 = c0
    self.c1 = c1
    self.c2 = c2
    self.c3 = c3
    self.c4 = c4
    self.c5 = c5
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1), AnyView(c2), AnyView(c3), AnyView(c4), AnyView(c5)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView6: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}

public struct TupleView7<A: View, B: View, C: View, D: View, E: View, F: View, G: View>: View {
  let c0: A
  let c1: B
  let c2: C
  let c3: D
  let c4: E
  let c5: F
  let c6: G

  public init(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F, _ c6: G) {
    self.c0 = c0
    self.c1 = c1
    self.c2 = c2
    self.c3 = c3
    self.c4 = c4
    self.c5 = c5
    self.c6 = c6
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1), AnyView(c2), AnyView(c3), AnyView(c4), AnyView(c5), AnyView(c6)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView7: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}

public struct TupleView8<A: View, B: View, C: View, D: View, E: View, F: View, G: View, H: View>: View {
  let c0: A
  let c1: B
  let c2: C
  let c3: D
  let c4: E
  let c5: F
  let c6: G
  let c7: H

  public init(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F, _ c6: G, _ c7: H) {
    self.c0 = c0
    self.c1 = c1
    self.c2 = c2
    self.c3 = c3
    self.c4 = c4
    self.c5 = c5
    self.c6 = c6
    self.c7 = c7
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1), AnyView(c2), AnyView(c3), AnyView(c4), AnyView(c5), AnyView(c6), AnyView(c7)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView8: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}

public struct TupleView9<A: View, B: View, C: View, D: View, E: View, F: View, G: View, H: View, I: View>: View {
  let c0: A
  let c1: B
  let c2: C
  let c3: D
  let c4: E
  let c5: F
  let c6: G
  let c7: H
  let c8: I

  public init(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F, _ c6: G, _ c7: H, _ c8: I) {
    self.c0 = c0
    self.c1 = c1
    self.c2 = c2
    self.c3 = c3
    self.c4 = c4
    self.c5 = c5
    self.c6 = c6
    self.c7 = c7
    self.c8 = c8
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1), AnyView(c2), AnyView(c3), AnyView(c4), AnyView(c5), AnyView(c6), AnyView(c7), AnyView(c8)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView9: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}

public struct TupleView10<A: View, B: View, C: View, D: View, E: View, F: View, G: View, H: View, I: View, J: View>: View {
  let c0: A
  let c1: B
  let c2: C
  let c3: D
  let c4: E
  let c5: F
  let c6: G
  let c7: H
  let c8: I
  let c9: J

  public init(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F, _ c6: G, _ c7: H, _ c8: I, _ c9: J) {
    self.c0 = c0
    self.c1 = c1
    self.c2 = c2
    self.c3 = c3
    self.c4 = c4
    self.c5 = c5
    self.c6 = c6
    self.c7 = c7
    self.c8 = c8
    self.c9 = c9
  }

  public var body: Never {
    fatalError("TupleView has no body of its own")
  }

  var tupleChildren: [AnyView] {
    return [AnyView(c0), AnyView(c1), AnyView(c2), AnyView(c3), AnyView(c4), AnyView(c5), AnyView(c6), AnyView(c7), AnyView(c8), AnyView(c9)]
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in tupleChildren {
      let size = child._size(fitting: proposal)
      height += size.height
      width = max(width, size.width)
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in tupleChildren {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension TupleView10: ChildListProvider {
  var childList: [AnyView] {
    return tupleChildren
  }
}
