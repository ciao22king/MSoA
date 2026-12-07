import AppKit
import CoreGraphics

/// Push button, mirroring SwiftUI.Button(action:label:). The action is
/// stored and never invoked by the snapshot path; a host that handles
/// mouse events would call perform().
public struct Button: SwiftUI.View {
  private let title: String
  private let action: () -> Void

  public init(action: () -> Void, label: () -> some SwiftUI.View) {
    self.action = action
    self.title = label().body.string
  }

  public var body: some SwiftUI.View { self }

  public func perform() { action() }

  private func attributed() -> NSAttributedString {
    NSAttributedString(string: title, attributes: [
      .font: NSFont.systemFont(ofSize: 16),
      .foregroundColor: NSColor.white,
    ])
  }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    let size = measureAttributed(attributed())
    return CGSize(width: size.width + 24, height: size.height + 12)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    ctx.saveGState()
    ctx.setFillColor(NSColor(red: 0.85, green: 0.35, blue: 0.35, alpha: 1.0).cgColor)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()
    drawAttributed(attributed(), in: rect, ctx: ctx)
  }

  private func measureAttributed(_ string: NSAttributedString) -> CGSize {
    let size = string.size()
    return CGSize(width: ceil(size.width), height: ceil(size.height))
  }
}

/// ForEach over a Range<Int>, mirroring SwiftUI.ForEach where the data
/// is a sequence of identifiable items. For our demo we provide the
/// Range<Int> variant that SwiftUI code uses for indices.
public struct ForEach<Data: Swift.Collection, Content: SwiftUI.View>: SwiftUI.View
where Data.Element == Int {
  public let data: Data
  public let content: (Int) -> Content

  public init(_ data: Data, @ViewBuilder content: @escaping (Int) -> Content) {
    self.data = data
    self.content = content
  }

  public var body: some SwiftUI.View {
    ForEachBody(data: data, content: content)
  }
}

/// Internal representation that keeps the ForEach content closure.
private struct ForEachBody<Data: Swift.Collection, Content: SwiftUI.View>: SwiftUI.View
where Data.Element == Int {
  let data: Data
  let content: (Int) -> Content

  var body: some SwiftUI.View { self }

  public func intrinsicSize(that fits: CGSize) -> CGSize {
    var width: CGFloat = 0
    var height: CGFloat = 0
    var count = 0
    for index in data {
      let size = content(index).intrinsicSize(that: fits)
      width = max(width, size.width)
      height += size.height
      count += 1
    }
    if count > 1 {
      height += 6 * CGFloat(count - 1)
    }
    return CGSize(width: width, height: height)
  }

  public func render(_ ctx: CGContext, in rect: CGRect) {
    let total = intrinsicSize(that: rect.size)
    var y = rect.midY + total.height / 2
    for index in data {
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
      y -= 6
    }
  }
}

/// Identifiable conformance for Int so ForEach over a Range or array of
/// integers behaves like the real SwiftUI.ForEach.
extension Int: SwiftUI.Identifiable {
  public var id: Int { self }
}
