// swift-tools-version:5.9
// Wraps the official llama.cpp XCFramework release so the app can `import llama`.
// To update: pick a release from https://github.com/ggml-org/llama.cpp/releases,
// then run `swift package compute-checksum llama-<tag>-xcframework.zip`.
import PackageDescription

let package = Package(
    name: "LlamaCpp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LlamaCpp", targets: ["llama"]),
    ],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13171/llama-b13171-xcframework.zip",
            checksum: "63ce4af225bd12da9bfde5afe81bcb4e98c9e18a7d8ca6781e8dbc978870a271"
        ),
    ]
)
