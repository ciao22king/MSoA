import AppKit
import SwiftUI
import SwiftUI2Render

// MARK: - Demo app written for the real SwiftUI surface

struct ContentView: SwiftUI.View {
  var body: some SwiftUI.View {
    VStack(spacing: 12) {
      Text("Hello, macOS 10.13")
        .font(.system(size: 24))
        .foregroundColor(.white)

      HStack(spacing: 8) {
        Text("Count:").foregroundColor(.gray)
        Text("0").font(.system(size: 20)).foregroundColor(.white)
      }

      Button(action: {}) {
        Text("Tap")
      }

      ForEach(0..<3) { index in
        Text("row \(index)")
          .frame(width: 120, height: 40)
          .background(Color.gray)
      }
    }
    .padding(24)
  }
}

// MARK: - Entry point

let arguments = CommandLine.arguments
guard let snapshotPath = arguments.indices.contains(1) ? arguments[1] : nil,
      let sizeArgument = arguments.indices.contains(3) ? arguments[3] : nil,
      snapshotPath.hasSuffix(".png"),
      sizeArgument.hasPrefix("--size") else {
  print("usage: SwiftUI2Demo --snapshot <path.png> --size WxH")
  exit(2)
}

let dimensions = sizeArgument.dropFirst(7).split(separator: "x").compactMap { Int($0) }
guard dimensions.count == 2, dimensions[0] > 0, dimensions[1] > 0 else {
  print("error: --size must look like 400x300")
  exit(2)
}

let root = ContentView()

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
