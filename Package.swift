// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ApogeeBuddy",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ApogeeBuddy",
            path: "Sources/ApogeeBuddy"
        ),
        .testTarget(
            name: "ApogeeBuddyTests",
            dependencies: ["ApogeeBuddy"],
            path: "Tests/ApogeeBuddyTests"
        ),
    ]
)
