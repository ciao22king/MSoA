import AppKit

/// Result builder that turns a block of view expressions into an array of
/// children, mirroring SwiftUI.ViewBuilder. We support 0..10 buildBlock,
/// buildExpression, buildIf, buildEither(first:) and buildEither(second:)
/// so that SwiftUI source code written with these constructs compiles
/// against our module.
@resultBuilder
public struct ViewBuilder {
  public static func buildBlock() -> [SwiftUI.View] { [] }
  public static func buildBlock(_ component: SwiftUI.View) -> [SwiftUI.View] { [component] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View) -> [SwiftUI.View] { [c0, c1] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View, _ c2: SwiftUI.View) -> [SwiftUI.View] { [c0, c1, c2] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View, _ c2: SwiftUI.View, _ c3: SwiftUI.View) -> [SwiftUI.View] { [c0, c1, c2, c3] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View, _ c2: SwiftUI.View, _ c3: SwiftUI.View, _ c4: SwiftUI.View) -> [SwiftUI.View] { [c0, c1, c2, c3, c4] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View, _ c2: SwiftUI.View, _ c3: SwiftUI.View, _ c4: SwiftUI.View, _ c5: SwiftUI.View) -> [SwiftUI.View] { [c0, c1, c2, c3, c4, c5] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View, _ c2: SwiftUI.View, _ c3: SwiftUI.View, _ c4: SwiftUI.View, _ c5: SwiftUI.View, _ c6: SwiftUI.View) -> [SwiftUI.View] { [c0, c1, c2, c3, c4, c5, c6] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View, _ c2: SwiftUI.View, _ c3: SwiftUI.View, _ c4: SwiftUI.View, _ c5: SwiftUI.View, _ c6: SwiftUI.View, _ c7: SwiftUI.View) -> [SwiftUI.View] { [c0, c1, c2, c3, c4, c5, c6, c7] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View, _ c2: SwiftUI.View, _ c3: SwiftUI.View, _ c4: SwiftUI.View, _ c5: SwiftUI.View, _ c6: SwiftUI.View, _ c7: SwiftUI.View, _ c8: SwiftUI.View) -> [SwiftUI.View] { [c0, c1, c2, c3, c4, c5, c6, c7, c8] }
  public static func buildBlock(_ c0: SwiftUI.View, _ c1: SwiftUI.View, _ c2: SwiftUI.View, _ c3: SwiftUI.View, _ c4: SwiftUI.View, _ c5: SwiftUI.View, _ c6: SwiftUI.View, _ c7: SwiftUI.View, _ c8: SwiftUI.View, _ c9: SwiftUI.View) -> [SwiftUI.View] { [c0, c1, c2, c3, c4, c5, c6, c7, c8, c9] }

  public static func buildExpression<V: SwiftUI.View>(_ expression: V) -> [SwiftUI.View] { [expression] }
  public static func buildExpression(_ expression: SwiftUI.EmptyView) -> [SwiftUI.View] { [] }

  public static func buildIf(_ component: SwiftUI.View?) -> [SwiftUI.View] {
    guard let component = component else { return [] }
    return [component]
  }

  public static func buildEither(first component: [SwiftUI.View]) -> [SwiftUI.View] { component }
  public static func buildEither(second component: [SwiftUI.View]) -> [SwiftUI.View] { component }
}
