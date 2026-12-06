// Snapshot tool: builds a tree, lays it out and outputs a PNG.
import AppKit
import CoreGraphics
import SwiftUI2
import SwiftUI2DemoKit
import SwiftUI2

/// A standalone demo executable whose only job is to produce a PNG from
/// a SwiftUI object tree. It is layed out as a single NSView host.
final class SnapshotDemoApp {
  static let shared = SnapshotDemoApp()

  let host = NSView()
  let view: View
  var state = _Counter()

  init() {
    self.view = VStack {
      Text("Hello, macOS 10.13").font(NSFont.systemFont(ofSize: 28)).foregroundColor(.black)
      Text("Layout engine: shrink, choose size.").foregroundColor(.gray)
      Button("tap me") {
        state.increment()
      }
      Text(String("\(state.count) taps")).font(NSFont.systemFont(ofSize: 24))
      ForEach([0, 1, 2]) { i in
        Text("row \(i)").frame(width: 120, height: 40)
      }
    }
    .padding(40)
  }

  func snapshot(size: CGSize, to path: String) {
    guard let cgContext = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), shouldInterpolate: false, bytesPerRow: 0) else {
      fatalError("cannot create context")
    }
    // Fill a white background.
    cgContext.setFillColor( NSColor.white.cgColor )
    cgContext.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))

    // Build the tree and render.
    layoutTree(view, in: CGRect(origin: .zero, size: size))
    view.render(cgContext, in: CGRect(origin: .zero, size: size))
    guard let cgImage = cgContext.makeImage() else { fatalError("no image") }
    guard let nsImage = NSImage(cgImage: cgImage, size: size) else { fatalError("no ns Image") }
    if let tiff = nsImage.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) {
      bitmap.save(to: URL(fileURLWithPath: path), as: .png, completionHandler: nil)
    }
  }
}

@resultBuilder
@resultBuilder
struct ViewBuilderDemo {
  static func buildBlock(_ views: View...) -> [View] {
    views
  }
}

struct ForEach<Content: View> {
  let content: (Int) -> Content
  init(_ content: @escaping (Int) -> Content) { self.content = content }
  func callAsFunction() -> [View] {
    return (0..<3).map { content($0) }
  }
}

final class _Counter {
  var count: Int
  init() { self.count = 0 }
  func increment() { count += 1 }
}

/// View protocol conformance used only inside the demo tree; the library
/// runtime will lay out every view in its frame.
final class Button: View {
  let title: String
  let action: () -> Void
  init(_ title: String, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }
  func render(_ ctx: CGContext, in rect: CGRect) {
    let str = title as NSString
    let attr = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 16), NSAttributedString.Key.foregroundColor: NSColor.labelColor]
    ctx.saveGState()
    let rects = str.boundingRect(with: CGSize(width: rect.width, height: rect.height), options: [.usesLineFragmentOrigin], attributes: attr, context: nil)
    let drawY = rect.minY + (rect.height - rects.height) / 2
    let drawRect = CGRect(x: rect.minX, y: drawY, width: rect.width, height: rects.height)
    ctx.setFillColor(NSColor(red: 0.85, green: 0.35, blue: 0.35, alpha: 1).cgColor)
    ctx.fill(drawRect)
    ctx.setShouldAntialias(true)
    ctx.setFillColor(NSColor.labelColor.cgColor)
    ctx.setFont(NSFont.systemFont(ofSize: 16))
    ctx.draw(attributedString: NSAttributedString(string: str, attributes: attr), in: drawRect)
    ctx.restoreGState()
    if let event = NSApp.currentEvent, event.type == .leftMouseDown, drawRect.contains(event.locationInWindow) {
      action()
    }
  }
  func intrinsicSize(that fits: CGSize) -> CGSize {
    let str = title as NSString
    let attr = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 16)]
    let rects = str.boundingRect(with: CGSize(width: fits.width > 0 ? fits.width : 1000, height: fits.height > 0 ? fits.height : 100, options: [.usesLineFragmentOrigin], attributes: attr, context: nil)
    return CGSize(width: ceil(rects.width) + 24, height: ceil(rects.height) + 12)
  }
}
