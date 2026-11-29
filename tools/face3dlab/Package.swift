// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "face3dlab",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "/Users/hunter/Dev/HumanHD"),
        .package(name: "RealityHD", path: "/Users/hunter/Dev/RealityHD"),
    ],
    targets: [
        .executableTarget(
            name: "face3dlab",
            dependencies: [
                .product(name: "HumanHD", package: "HumanHD"),
                .product(name: "RealityHD", package: "RealityHD"),
            ]),
    ],
    swiftLanguageModes: [.v5]
)
