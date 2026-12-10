// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Islet",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Islet", targets: ["Islet"])
    ],
    targets: [
        .executableTarget(
            name: "Islet",
            path: "Sources/Islet"
        )
    ],
    swiftLanguageModes: [.v5]
)
