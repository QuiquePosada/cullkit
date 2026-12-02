// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "CullKitCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "CullKitCore", targets: ["CullKitCore"])
    ],
    targets: [
        .target(name: "CullKitCore"),
        .testTarget(name: "CullKitCoreTests", dependencies: ["CullKitCore"])
    ]
)
