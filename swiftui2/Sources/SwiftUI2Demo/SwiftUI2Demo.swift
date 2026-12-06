// Snapshot tool: builds a tree, lays it out and outputs a PNG.
import AppKit
import CoreGraphics
import SwiftUI2

protocol View {
  func sizeThatFits(_ proposal: CGSize) -> CGSize
  func render(_ ctx: CGContext, in rect: CGRect)
}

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
      Text(String(state.count)).font(NSFont.systemFont(ofSize: 24))
      ForEach { i in
        Text("row \(i)").frame(width: 120, height: 40)
      }
    }
    .padding(40)
  }

  func snapshot(size: CGSize, to path: String) {
    let width = Int(size.width)
    let height = Int(size.height)
    let bytesPerRow = width * 4
    var bitmapInfo: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
    bitmapInfo |= CGBitmapInfo.byteOrder32Little.rawValue
    guard let cgContext = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else {
      fatalError("cannot create context")
    }
    cgContext.setFillColor(NSColor.white.cgColor)
    cgContext.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))

    layoutTree(view, in: CGRect(origin: .zero, size: size))
    view.render(cgContext, in: CGRect(origin: .zero, size: size))
    guard let cgImage = cgContext.makeImage() else { fatalError("no image") }
    let nsImage = NSImage(cgImage: cgImage, size: size)
    if let tiff = nsImage.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) {
      bitmap.save(to: URL(fileURLWithPath: path), as: NSBitmapImageRep.FileType.png, completionHandler: nil)
    }
  }
}

struct ForEach {
  let content: (Int) -> View
  init(_ content: @escaping (Int) -> View) { self.content = content }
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
    let rects = str.boundingRect(with: CGSize(width: rect.width, height: rect.height), options: [.usesLineFragmentOrigin], attributes: attr)
    let drawY = rect.minY + (rect.height - rects.height) / 2
    let drawRect = CGRect(x: rect.minX, y: drawY, width: rect.width, height: rects.height)
    ctx.setFillColor(NSColor(red: 0.85, green: 0.35, blue: 0.35, alpha: 1).cgColor)
    ctx.fill(drawRect)
    ctx.restoreGState()
    ctx.setShouldAntialias(true)
    ctx.setFillColor(NSColor.labelColor.cgColor)
    if let cgFont = NSFont.systemFont(ofSize: 16).cgFont {
      ctx.setFont(cgFont)
    }
    ctx.draw(attributedString: NSAttributedString(string: str, attributes: attr), in: drawRect)
    if let event = NSApp.currentEvent, event.type == .leftMouseDown, drawRect.contains(event.locationInWindow) {
      action()
    }
  }

  func intrinsicSize(that fits: CGSize) -> CGSize {
    let str = title as NSString
    let attr = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 16)]
    let rects = str.boundingRect(with: CGSize(width: fits.width > 0 ? fits.width : 1000, height: fits.height > 0 ? fits.height : 100, options: [.usesLineFragmentOrigin], attributes: attr))
    return CGSize(width: ceil(rects.width) + 24, height: ceil(rects.height) + 12)
  }
}

extension NSFont {
  var cgFont: CGFont? {
    return self.cgFont
  }
}
