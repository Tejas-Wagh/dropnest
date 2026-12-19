// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Dropnest",
    platforms: [.macOS(.v13)],
    targets: [
        // Everything that touches the user's files lives here, free of UI, so it can be tested.
        .target(name: "DropnestCore"),
        .executableTarget(name: "Dropnest", dependencies: ["DropnestCore"]),
        .testTarget(name: "DropnestCoreTests", dependencies: ["DropnestCore"]),
        .testTarget(name: "DropnestTests", dependencies: ["Dropnest", "DropnestCore"]),
    ]
)
