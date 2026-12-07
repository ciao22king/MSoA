import AppKit
import CoreGraphics
import SwiftUI

/// Render a view tree into a PNG without a window server, and report how many
/// pixels were really painted, so a caller can prove something was drawn.
///
/// This lives outside the SwiftUI module on purpose: SwiftUI describes and
/// lays out a view, the host decides how to put it on screen.
public enum SnapshotError: Error {
  case cannotCreateContext
  case cannotMakeImage
  case cannotEncodePNG
}

public struct SnapshotResult {
  public let width: Int
  public let height: Int
  public let paintedPixels: Int

  public init(width: Int, height: Int, paintedPixels: Int) {
    self.width = width
    self.height = height
    self.paintedPixels = paintedPixels
  }
}

public func renderPNG<V: View>(of root: V, width: Int, height: Int, to path: String) throws -> SnapshotResult {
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

  root._paint(into: ctx, in: bounds)

  var painted = 0
  if let data = ctx.data {
    let bytes = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
    var offset = 0
    while offset + 3 < bytesPerRow * height {
      let red = Int(bytes[offset])
      let green = Int(bytes[offset + 1])
      let blue = Int(bytes[offset + 2])
      if red < 250 || green < 250 || blue < 250 {
        painted += 1
      }
      offset += 4
    }
  }

  guard let image = ctx.makeImage() else {
    throw SnapshotError.cannotMakeImage
  }
  let rep = NSBitmapImageRep(cgImage: image)
  guard let png = rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]) else {
    throw SnapshotError.cannotEncodePNG
  }
  try png.write(to: URL(fileURLWithPath: path))

  return SnapshotResult(width: width, height: height, paintedPixels: painted)
}
