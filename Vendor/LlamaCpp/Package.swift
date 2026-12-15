// swift-tools-version:5.9
// llama.cpp (MIT, ggml-org) as its official prebuilt xcframework, for Voice In's on-device
// formatting model. SwiftPM fetches the zip at resolve time and checks it against the checksum,
// so no binary lives in this repo. To update: pick a release, then
//   swift package compute-checksum llama-bNNNNN-xcframework.zip
// The macOS slice is universal (arm64 + x86_64) and needs macOS 13.3.
import PackageDescription

let package = Package(
    name: "LlamaCpp",
    platforms: [.macOS("13.3")],
    products: [.library(name: "LlamaCpp", targets: ["llama"])],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13298/llama-b13298-xcframework.zip",
            checksum: "fd091bdcf65efe209dd37c7bdb46f6e4c615bce8e1654cd9a9d2c20999aa6f3b"
        ),
    ]
)
