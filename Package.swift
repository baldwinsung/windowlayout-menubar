// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WindowLayoutMenuBar",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "WindowLayoutMenuBar", targets: ["WindowLayoutMenuBar"])
    ],
    targets: [
        .executableTarget(name: "WindowLayoutMenuBar", path: "Sources/WindowLayoutMenuBar")
    ]
)
