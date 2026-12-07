// swift-tools-version:5.4
import PackageDescription

// SwiftUI: a from-scratch, source-level reimplementation of the SwiftUI
// *surface* for macOS 10.13. It is not Apple's SwiftUI and never pretends to
// be: it is a module named "SwiftUI" whose public types and signatures are
// written to match the real SwiftUI surface, so source code written for the
// real SwiftUI compiles against this module without changing a line apart
// from switching the dependency. It ships no window server and no app
// lifecycle: it is a layout and drawing substrate you can drop into a
// snapshot or headless test target.
//
// Honesty: an app already compiled against the real SwiftUI cannot use this
// module - the mangled type names, witness tables and runtime metadata are
// Apple's. This needs the sources, rebuilt with this module.
let package = Package(
  name: "SwiftUI",
  platforms: [.macOS(.v10_13)],
  products: [
    .library(name: "SwiftUI", targets: ["SwiftUI"]),
    .executable(name: "SwiftUI2Demo", targets: ["SwiftUI2Demo"]),
  ],
  targets: [
    .target(
      name: "SwiftUI",
      dependencies: [],
      path: "Sources/SwiftUI2",
      swiftSettings: [
        .unsafeFlags(["-module-name", "SwiftUI"]),
      ]
    ),
    .target(
      name: "SwiftUI2Render",
      dependencies: ["SwiftUI"],
      path: "Sources/SwiftUI2Render"
    ),
    .executableTarget(
      name: "SwiftUI2Demo",
      dependencies: ["SwiftUI", "SwiftUI2Render"]
    ),
  ]
)
