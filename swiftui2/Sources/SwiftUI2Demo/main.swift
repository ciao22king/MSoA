import AppKit
import CoreGraphics
import SwiftUI2

/// Counter the demo button mutates. The snapshot path draws the value before
/// any tap, so it reads 0 here; the point is that the tree holds real state.
final class Counter {
  var value: Int = 0
  func bump() {
    value += 1
  }
}

func argument(after flag: String, in arguments: [String]) -> String? {
  guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
    return nil
  }
  return arguments[index + 1]
}

let arguments = CommandLine.arguments
guard let snapshotPath = argument(after: "--snapshot", in: arguments),
      let sizeArgument = argument(after: "--size", in: arguments) else {
  print("usage: SwiftUI2Demo --snapshot <path.png> --size WxH")
  exit(2)
}

let dimensions = sizeArgument.split(separator: "x").compactMap { Int($0) }
guard dimensions.count == 2, dimensions[0] > 0, dimensions[1] > 0 else {
  print("error: --size must look like 400x300")
  exit(2)
}

let counter = Counter()

let root: View = VStack(spacing: 12) {
  Text("Hello, macOS 10.13")
    .font(NSFont.systemFont(ofSize: 28))
    .foregroundColor(NSColor.black)
  Text("Layout engine: propose, choose, render.")
    .foregroundColor(NSColor.gray)
  HStack(spacing: 6) {
    Text("Count:")
    Text(String(counter.value)).font(NSFont.systemFont(ofSize: 20))
  }
  Button("tap me") {
    counter.bump()
  }
  ForEach(0..<3) { index in
    Text("row \(index)")
      .frame(width: 120, height: 40)
      .background(NSColor(red: 0.93, green: 0.93, blue: 0.95, alpha: 1.0))
  }
}
.padding(24)

do {
  let result = try renderPNG(of: root, width: dimensions[0], height: dimensions[1], to: snapshotPath)
  print("snapshot: \(result.width)x\(result.height), painted pixels: \(result.paintedPixels)")
  if result.paintedPixels == 0 {
    print("error: the snapshot is blank")
    exit(1)
  }
} catch {
  print("error: \(error)")
  exit(1)
}
