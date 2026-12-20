// swift-tools-version:5.9
import PackageDescription

// The desktop app target uses SwiftUI and Apple's Virtualization.framework, so it
// is only part of the package on macOS. On Linux (used to run the core tests in CI)
// only MunnaCore and its tests are built.
var products: [Product] = [
    .library(name: "MunnaCore", targets: ["MunnaCore"])
]
var targets: [Target] = [
    .target(name: "MunnaCore", path: "Sources/MunnaCore")
]

#if os(macOS)
products.append(.executable(name: "MunnaOSDesktop", targets: ["MunnaOSDesktop"]))
targets.append(.executableTarget(
    name: "MunnaOSDesktop",
    dependencies: ["MunnaCore"],
    path: "Sources/MunnaOSDesktop"
))
#endif

targets.append(.testTarget(
    name: "MunnaCoreTests",
    dependencies: ["MunnaCore"],
    path: "Tests/MunnaCoreTests"
))

let package = Package(
    name: "MunnaOSDesktop",
    platforms: [.macOS(.v13)],
    products: products,
    targets: targets
)
