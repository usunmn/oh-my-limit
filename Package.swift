// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OhMyLimit",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "OhMyLimit", targets: ["OhMyLimit"]),
        .library(name: "OhMyLimitCore", targets: ["OhMyLimitCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/steipete/CodexBar.git",
                 revision: "1a9a8cba8b445d351b10a263bbe7317e8b0cd486"),
    ],
    targets: [
        .target(name: "OhMyLimitCore", dependencies: [
            .product(name: "CodexBarCore", package: "CodexBar"),
        ]),
        .executableTarget(name: "OhMyLimit", dependencies: ["OhMyLimitCore"]),
        .testTarget(name: "OhMyLimitCoreTests", dependencies: [
            "OhMyLimitCore", .product(name: "CodexBarCore", package: "CodexBar"),
        ]),
    ]
)
