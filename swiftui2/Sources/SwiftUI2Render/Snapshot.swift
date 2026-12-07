import AppKit
import CoreGraphics
import SwiftUI

/// Render a SwiftUI-tree root into a PNG without a window server, and report
/// how many pixels were actually painted so a caller can prove something was
/// drawn. This lives in the render support target, not in the SwiftUI module,
/// so the public SwiftUI surface stays identical to the real one.
public enum SnapshotError: Error {
  case cannotCreateContext
  case cannotMakeImage
  case cannotEncodePNG
}

public struct SnapshotResult {
  public let width: Int
  public let height: Int
  public let paintedPixels: Int
}

public func renderPNG(of root: SwiftUI.View, width: Int, height: Int, to path: String) throws -> SnapshotResult {
  let bytesPerRow = width * 4
  let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
  guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: bitmapInfo
  ) else {
    throw SnapshotError.cannotCreateContext
  }

  let bounds = CGRect(x: 0, y: 0, width: width, height: height)
  ctx.setFillColor(NSColor.white.cgColor)
  ctx.fill(bounds)
  root.render(ctx, in: bounds)

  var painted = 0
  if let data = ctx.data {
    let bytes = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
    var offset = 0
    while offset + 3 < bytesPerRow * height {
      let r = Int(bytes[offset])
      let g = Int(bytes[offset + 1])
      let b = Int(bytes[offset + 2])
      if r < 250 || g < 250 || b < 250 {
        painted += 1
      }
      offset += 4
    }
  }

  guard let image = ctx.makeImage() else {
    throw SnapshotError.cannotMakeImage
  }
  let rep = NSBitmapImageRep(cgImage: image)
  guard let png = rep.representation(using: .png, properties: [:]) else {
    throw SnapshotError.cannotEncodePNG
  }
  try png.write(to: URL(fileURLWithPath: path))
  return SnapshotResult(width: width, height: height, paintedPixels: painted)
}

extension SwiftUI.View {
  /// Convenience for our snapshot code: propose the owner size and render.
  func render(in bounds: CGRect, context: CGContext) {
    render(context, in: bounds)
  }
}
