// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AskSpectra",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "AskSpectra", targets: ["AskSpectra"])],
    targets: [
        .target(name: "AskSpectra", resources: [.process("Resources")]),
        .testTarget(name: "AskSpectraTests", dependencies: ["AskSpectra"])
    ]
)
