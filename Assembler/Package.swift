// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Assembler",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AssemblerCore", targets: ["AssemblerCore"]),
    ],
    targets: [
        .target(
            name: "AssemblerCore",
            path: "Sources/AssemblerCore"
        ),
        .testTarget(
            name: "AssemblerCoreTests",
            dependencies: ["AssemblerCore"],
            path: "Tests/AssemblerCoreTests"
        ),
    ]
)
