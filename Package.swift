// swift-tools-version:5.10
// Only used to test the non-UI code from the command line. The app itself is built from Decanter.xcodeproj.
import PackageDescription

let package = Package(
    name: "BottleKit",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "BottleKit", path: "Decanter/Core"),
        .testTarget(name: "BottleKitTests", dependencies: ["BottleKit"], path: "Tests/BottleKitTests"),
    ]
)
