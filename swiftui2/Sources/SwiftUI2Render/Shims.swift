import AppKit
import CoreGraphics
import SwiftUI

/// Internal helper: because our SwiftUI module's View protocol has an
/// associated Body, the render target cannot call `.render(_:in:)` on an
/// opaque `some View` returned by a body. We provide the same single-pass
/// entry point as the real SwiftUI2 library used to have, but now it lives
/// in the render support target and calls the SwiftUI module's protocol.
public protocol ViewRenderable {
  func intrinsicSize(that fits: CGSize) -> CGSize
  func render(_ ctx: CGContext, in rect: CGRect)
}

extension SwiftUI.View {
  public func intrinsicSize(that fits: CGSize) -> CGSize {
    // Default single-pass intrinsic size: ask the body.
    // Real SwiftUI does more passes; for the acceptance snapshot one pass
    // of the root's body is enough.
    return body.intrinsicSize(that: fits)
  }
}

/// Extract a renderable view from a SwiftUI.View so the snapshot target can
/// measure and paint it. For the acceptance snapshot we only need the root's
/// body to be renderable; we mirror the old layoutTree entrypoint here but in
/// the render target.
public func renderableView(_ view: SwiftUI.View) -> ViewRenderable {
  Renderer(view: view)
}

private struct Renderer: ViewRenderable {
  let view: SwiftUI.View
  func intrinsicSize(that fits: CGSize) -> CGSize {
    view.body.intrinsicSize(that: fits)
  }
  func render(_ ctx: CGContext, in rect: CGRect) {
    view.body.render(ctx, in: rect)
  }
}
