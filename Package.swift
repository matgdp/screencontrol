// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenControl",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ScreenControl", targets: ["ScreenControl"])],
    targets: [
        .executableTarget(name: "ScreenControl"),
        .testTarget(name: "ScreenControlTests", dependencies: ["ScreenControl"])
    ]
)
