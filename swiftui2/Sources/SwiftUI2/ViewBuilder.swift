import AppKit

/// Result builder that turns a block of view expressions into an array of
/// children. This is a plain language feature: no runtime support needed.
@resultBuilder
public struct ViewBuilder {
  public static func buildBlock() -> [View] {
    return []
  }

  public static func buildBlock(_ components: View...) -> [View] {
    return components
  }

  public static func buildIf(_ component: View?) -> [View] {
    guard let component = component else { return [] }
    return [component]
  }

  public static func buildEither(first component: [View]) -> [View] {
    return component
  }

  public static func buildEither(second component: [View]) -> [View] {
    return component
  }
}
