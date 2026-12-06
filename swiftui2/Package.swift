// swift 5, strict concurrency off, macOS 10.13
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
      swiftSettings: [.enableExperimentalFeature("Automation"),
                      .unsafeFlags(["-Xfrontend", "-strict-concurrency=targeted"])],
      // build with zero dependencies: pure Swift + AppKit + CoreGraphics
    ),
    .executableTarget(
      name: "SwiftUI2Demo",
      dependencies: ["SwiftUI2"],
      swiftSettings: [.enableExperimentalFeature("Automation"),
                      .unsafeFlags(["-Xfrontend", "-strict-concurrency=targeted"])],
      path: "Sources/SwiftUI2Demo",
    ),
  ],
)
