// swift-tools-version:5.9
import PackageDescription

// This package exists only to unit-test the networking core (`swift test`) without Xcode
// or a simulator. The app and widget compile the same files directly; open
// SonosWidget.xcodeproj to build those.
let package = Package(
    name: "SonosCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    targets: [
        .target(name: "SonosCore", path: "Shared/Core"),
        .testTarget(name: "SonosCoreTests", dependencies: ["SonosCore"], path: "Tests/SonosCoreTests"),
    ]
)
