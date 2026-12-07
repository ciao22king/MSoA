import CoreGraphics
import SwiftUI

/// Re-export the render PNG entry point from the SwiftUI2Render target so
/// the demo target can call it directly. The real implementation lives in
/// Snapshot.swift within this target.
public typealias SnapshotResult = SwiftUI2Render.SnapshotResult
public typealias SnapshotError = SwiftUI2Render.SnapshotError

/// Convenience wrapper used by the demo target. It calls renderPNG directly.
public func snapshot(root: SwiftUI.View, width: Int, height: Int, to path: String) throws -> SnapshotResult {
  try renderPNG(of: root, width: width, height: height, to: path)
}
