// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Nitidel",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Nitidel", path: "Sources/Nitidel")
    ]
)
