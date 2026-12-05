// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "ReaderCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "ReaderCore", targets: ["ReaderCore"]),
        .executable(name: "make-starters", targets: ["make-starters"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pdxmph/socialspec-core", from: "0.1.0"),
        .package(url: "https://github.com/swiftlang/swift-markdown", from: "0.5.0"),
        .package(url: "https://github.com/scinfu/SwiftSoup", from: "2.7.0"),
    ],
    targets: [
        .target(
            name: "ReaderCore",
            dependencies: [
                .product(name: "SocialSpecCore", package: "socialspec-core"),
                .product(name: "Markdown", package: "swift-markdown"),
                .product(name: "SwiftSoup", package: "SwiftSoup"),
            ],
            resources: [.process("Resources")]
        ),
        .executableTarget(name: "make-starters", dependencies: ["ReaderCore"]),
        .testTarget(name: "ReaderCoreTests", dependencies: ["ReaderCore"], resources: [.copy("Fixtures")]),
    ]
)
