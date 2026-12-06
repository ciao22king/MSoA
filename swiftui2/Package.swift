// swift-tools-version:5.4
import PackageDescription

// SwiftUI2: a from-scratch, source-level Swift UI framework for macOS 10.13.
// It is not Apple's SwiftUI and never pretends to be: no module named
// SwiftUI is provided, no Apple code is used, and an app that was already
// compiled against the real SwiftUI cannot use it (Swift ABI, mangled
// metadata, witness tables). It is for apps whose sources you can rebuild.
let package = Package(
  name: "SwiftUI2",
  platforms: [.macOS(.v10_13)],
  products: [
    .library(name: "SwiftUI2", targets: ["SwiftUI2"]),
    .executable(name: "SwiftUI2Demo", targets: ["SwiftUI2Demo"]),
  ],
  targets: [
    .target(name: "SwiftUI2"),
    .executableTarget(
      name: "SwiftUI2Demo",
      dependencies: ["SwiftUI2"],
      // macOS 10.13 has no Swift dylibs in the OS: link the standard library
      // statically so the binary has no /usr/lib/swift dependency at all.
      linkerSettings: [.unsafeFlags(["-static-stdlib"])]
    ),
  ]
)
