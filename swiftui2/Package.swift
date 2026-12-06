// swift-tools-version:5.4
import PackageDescription

let package = Package(
  name: "SwiftUI2Demo",
  platforms: [.macOS(.v10_13)],
  products: [
    .library(name: "SwiftUI2", targets: ["SwiftUI2"]),
    .executable(name: "SwiftUI2Demo", targets: ["SwiftUI2Demo"]),
  ],
  targets: [
    .target(
      name: "SwiftUI2",
      dependencies: [],
      swiftSettings: [.unsafeFlags(["-Xfrontend", "-strict-concurrency=targeted"])]
    ),
    .executableTarget(
      name: "SwiftUI2Demo",
      dependencies: ["SwiftUI2", "SwiftUI2DemoKit"]
    ),
    .target(
      name: "SwiftUI2DemoKit",
      dependencies: ["SwiftUI2"]
    ),
  ],
)
