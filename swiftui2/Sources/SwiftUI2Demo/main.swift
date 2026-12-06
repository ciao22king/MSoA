import SwiftUI2
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 4,
      args.contains("--snapshot"),
      let snapshot = args.dropFirst().first(where: { $0.hasSuffix(".png") }),
      let sizeArg = args.dropFirst().first(where: { $0.hasPrefix("--size") }),
      let dims = sizeArg.dropFirst(7).split(separator: "x").compactMap({ Int($0) }),
      dims.count == 2 else {
        print("usage: SwiftUI2Demo --snapshot <png> --size WxH")
        fatalError("bad invocation")
}

let app = SnapshotDemoApp()
app.snapshot(size: CGSize(width: dims[0], height: dims[1]), to: snapshot)
print("snapshot written: \(snapshot)")
