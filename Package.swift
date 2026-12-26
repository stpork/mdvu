// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mdvu",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "mdvu", targets: ["mdvu"])],
    targets: [
        .executableTarget(
            name: "mdvu",
            path: "src/macos",
            resources: [
                .process("../../assets/document-policy.html"),
                .process("../../assets/diagram-renderer.js"),
                .process("../../assets/sidebar-policy.json"),
                .process("../../assets/toc-tree.js"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "mdvuTests", dependencies: ["mdvu"], path: "tests/macos")
    ]
)
