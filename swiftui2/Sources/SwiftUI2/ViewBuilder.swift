import CoreGraphics

/// The result builder that turns a list of views into a tree, with the
/// same entry points SwiftUI uses.
@resultBuilder
public struct ViewBuilder {
  public static func buildBlock() -> EmptyView {
    return EmptyView()
  }

  public static func buildBlock<Content: View>(_ content: Content) -> Content {
    return content
  }

  public static func buildBlock<A: View, B: View>(_ c0: A, _ c1: B) -> TupleView2<A, B> {
    return TupleView2(c0, c1)
  }

  public static func buildBlock<A: View, B: View, C: View>(_ c0: A, _ c1: B, _ c2: C) -> TupleView3<A, B, C> {
    return TupleView3(c0, c1, c2)
  }

  public static func buildBlock<A: View, B: View, C: View, D: View>(_ c0: A, _ c1: B, _ c2: C, _ c3: D) -> TupleView4<A, B, C, D> {
    return TupleView4(c0, c1, c2, c3)
  }

  public static func buildBlock<A: View, B: View, C: View, D: View, E: View>(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E) -> TupleView5<A, B, C, D, E> {
    return TupleView5(c0, c1, c2, c3, c4)
  }

  public static func buildBlock<A: View, B: View, C: View, D: View, E: View, F: View>(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F) -> TupleView6<A, B, C, D, E, F> {
    return TupleView6(c0, c1, c2, c3, c4, c5)
  }

  public static func buildBlock<A: View, B: View, C: View, D: View, E: View, F: View, G: View>(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F, _ c6: G) -> TupleView7<A, B, C, D, E, F, G> {
    return TupleView7(c0, c1, c2, c3, c4, c5, c6)
  }

  public static func buildBlock<A: View, B: View, C: View, D: View, E: View, F: View, G: View, H: View>(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F, _ c6: G, _ c7: H) -> TupleView8<A, B, C, D, E, F, G, H> {
    return TupleView8(c0, c1, c2, c3, c4, c5, c6, c7)
  }

  public static func buildBlock<A: View, B: View, C: View, D: View, E: View, F: View, G: View, H: View, I: View>(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F, _ c6: G, _ c7: H, _ c8: I) -> TupleView9<A, B, C, D, E, F, G, H, I> {
    return TupleView9(c0, c1, c2, c3, c4, c5, c6, c7, c8)
  }

  public static func buildBlock<A: View, B: View, C: View, D: View, E: View, F: View, G: View, H: View, I: View, J: View>(_ c0: A, _ c1: B, _ c2: C, _ c3: D, _ c4: E, _ c5: F, _ c6: G, _ c7: H, _ c8: I, _ c9: J) -> TupleView10<A, B, C, D, E, F, G, H, I, J> {
    return TupleView10(c0, c1, c2, c3, c4, c5, c6, c7, c8, c9)
  }

  public static func buildExpression<Content: View>(_ content: Content) -> Content {
    return content
  }

  public static func buildOptional<Content: View>(_ content: Content?) -> Content? {
    return content
  }

  public static func buildEither<TrueContent: View, FalseContent: View>(first: TrueContent) -> ConditionalContent<TrueContent, FalseContent> {
    return ConditionalContent(storage: .trueContent(first))
  }

  public static func buildEither<TrueContent: View, FalseContent: View>(second: FalseContent) -> ConditionalContent<TrueContent, FalseContent> {
    return ConditionalContent(storage: .falseContent(second))
  }
}

/// What an if/else becomes, with SwiftUI's public role.
public struct ConditionalContent<TrueContent: View, FalseContent: View>: View {
  enum Storage {
    case trueContent(TrueContent)
    case falseContent(FalseContent)
  }

  let storage: Storage

  public var body: Never {
    fatalError("ConditionalContent has no body of its own")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    switch storage {
    case .trueContent(let view): return view._size(fitting: proposal)
    case .falseContent(let view): return view._size(fitting: proposal)
    }
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    switch storage {
    case .trueContent(let view): view._paint(into: ctx, in: rect)
    case .falseContent(let view): view._paint(into: ctx, in: rect)
    }
  }
}

extension ConditionalContent: ChildListProvider {
  var childList: [AnyView] {
    switch storage {
    case .trueContent(let view): return children(of: view)
    case .falseContent(let view): return children(of: view)
    }
  }
}
