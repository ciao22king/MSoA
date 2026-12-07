import AppKit
import SwiftUI
import SwiftUI2Render

// This file is written the way an app is written against the real SwiftUI:
// a struct that conforms to View, a body built with the result builder, and
// no knowledge of how the module draws anything.
//
// One honest difference from a modern SwiftUI app: `var body: some View`
// needs opaque result types, which the Swift runtime only provides from
// macOS 10.15. On 10.13 the body is written as AnyView instead - same
// modifiers, same tree, explicit type.

struct ContentView: View {
  var body: AnyView {
    AnyView(
      VStack(spacing: 10) {
        Text("Hello, macOS 10.13")
          .font(.system(size: 24, weight: .semibold))
          .foregroundColor(.white)

        Text("A SwiftUI surface rebuilt from source.")
          .font(.system(size: 12))
          .foregroundColor(.gray)

        HStack(spacing: 6) {
          Text("Count:")
            .foregroundColor(.gray)
          Text("0")
            .font(.system(size: 20, weight: .bold))
            .foregroundColor(.white)
        }

        Button("tap me") {}

        ForEach(0..<3) { row in
          Text("row \(row)")
            .foregroundColor(.black)
            .frame(width: 160, height: 26)
            .background(Color(red: 0.93, green: 0.93, blue: 0.95))
        }
      }
      .padding(20)
      .background(Color(red: 0.11, green: 0.12, blue: 0.16))
    )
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

do {
  let result = try renderPNG(of: ContentView(), width: dimensions[0], height: dimensions[1], to: snapshotPath)
  print("snapshot: \(result.width)x\(result.height), painted pixels: \(result.paintedPixels)")
  if result.paintedPixels == 0 {
    print("error: the snapshot is blank")
    exit(1)
  }
} catch {
  print("error: \(error)")
  exit(1)
}
