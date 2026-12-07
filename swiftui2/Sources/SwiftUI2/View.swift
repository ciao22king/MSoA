import CoreGraphics

/// The protocol every view conforms to. Its shape is the one SwiftUI uses: a
/// view describes itself through `body`, and primitives have no body at all
/// (`Body == Never`).
///
/// The two underscored requirements are this module's layout contract: a
/// parent offers a size and the child answers, then the parent hands the
/// child a rect to paint into. They are public because the render target
/// lives in another module; no code written for real SwiftUI calls them.
public protocol View {
  associatedtype Body: View

  @ViewBuilder var body: Body { get }

  /// The size this view wants when a parent offers `proposal` points.
  func _size(fitting proposal: CGSize) -> CGSize

  /// Paint this view into `rect` of `ctx`.
  func _paint(into ctx: CGContext, in rect: CGRect)
}

public extension View {
  /// A view with a body is measured by asking its body.
  func _size(fitting proposal: CGSize) -> CGSize {
    return body._size(fitting: proposal)
  }

  /// A view with a body is painted by painting its body.
  func _paint(into ctx: CGContext, in rect: CGRect) {
    body._paint(into: ctx, in: rect)
  }
}

extension Never: View {
  public var body: Never {
    fatalError("Never has no body")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    fatalError("Never has no size")
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    fatalError("Never cannot be painted")
  }
}

/// Type-erased view, with the role SwiftUI gives it: a stack flattens its
/// children into this so layout code does not need to know their types.
public struct AnyView: View {
  private let sizeClosure: (CGSize) -> CGSize
  private let paintClosure: (CGContext, CGRect) -> Void

  public init<V: View>(_ view: V) {
    self.sizeClosure = { proposal in view._size(fitting: proposal) }
    self.paintClosure = { ctx, rect in view._paint(into: ctx, in: rect) }
  }

  public var body: Never {
    fatalError("AnyView is already erased")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    return sizeClosure(proposal)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    paintClosure(ctx, rect)
  }
}

/// A view whose children can be listed, so a stack can lay them out without
/// knowing which builder shortcut produced them.
protocol ChildListProvider {
  var childList: [AnyView] { get }
}

func children<V: View>(of view: V) -> [AnyView] {
  if let provider = view as? ChildListProvider {
    return provider.childList
  }
  return [AnyView(view)]
}

extension Optional: View where Wrapped: View {
  public var body: Never {
    fatalError("Optional has no body")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    guard let wrapped = self else { return CGSize.zero }
    return wrapped._size(fitting: proposal)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    guard let wrapped = self else { return }
    wrapped._paint(into: ctx, in: rect)
  }
}

extension Optional: ChildListProvider where Wrapped: View {
  var childList: [AnyView] {
    guard let wrapped = self else { return [] }
    return children(of: wrapped)
  }
}

/// The empty view, and what an `if` without `else` becomes.
public struct EmptyView: View {
  public init() {}

  public var body: Never {
    fatalError("EmptyView has no body")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    return CGSize.zero
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {}
}
