// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacWindowLayoutMenuBar",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MacWindowLayoutMenuBar", targets: ["MacWindowLayoutMenuBar"])
    ],
    targets: [
        .executableTarget(name: "MacWindowLayoutMenuBar", path: "Sources/MacWindowLayoutMenuBar")
    ]
)
