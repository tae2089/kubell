// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AlertsCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "AlertsCore", targets: ["AlertsCore"])
    ],
    targets: [
        .target(name: "AlertsCore"),
        .testTarget(name: "AlertsCoreTests", dependencies: ["AlertsCore"])
    ]
)
