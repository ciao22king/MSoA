import SwiftUI2DemoKit

let args = CommandLine.arguments
guard args.count >= 4,
      args.contains("--snapshot"),
      let snapshot = args.dropFirst().first(where: { $0.hasSuffix(".png") }),
      let sizeArg = args.dropFirst().first(where: { $0.hasPrefix("--size") }),
      let dimensions = sizeArg.dropFirst(7).split(separator: "x").compactMap({ Int($0) }),
      dimensions.count == 2 else {
        print("usage: SwiftUI2Demo --snapshot <png> --size WxH")
        fatalError("bad invocation")
}

let app = SnapshotDemoApp()
app.snapshot(size: CGSize(width: dimensions[0], height: dimensions[1]), to: snapshot)
print("snapshot written: \(snapshot)")
