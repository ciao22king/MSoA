import AppKit
import CoreGraphics

/// The one protocol every SwiftUI2 node conforms to.
///
/// Two passes, no Auto Layout: a parent proposes a size downwards
/// (`intrinsicSize(that:)`), the child answers with the size it wants, and
/// the parent then hands it a concrete rect to draw into (`render`).
public protocol View {
  func intrinsicSize(that fits: CGSize) -> CGSize
  func render(_ ctx: CGContext, in rect: CGRect)
}

public extension View {
  /// Convenience alias kept close to the wording used by other layout APIs.
  func sizeThatFits(_ proposal: CGSize) -> CGSize {
    return intrinsicSize(that: proposal)
  }
}

/// Type-erased view. Modifiers return this so a chain can mix concrete node
/// types without generics leaking into the public API.
public struct AnyView: View {
  private let base: View

  public init(_ view: View) {
    self.base = view
  }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    return base.intrinsicSize(that: fits)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    base.render(ctx, in: rect)
  }
}
