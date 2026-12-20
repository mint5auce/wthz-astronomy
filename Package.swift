// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WTHzAstronomy",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "WTHzAstronomy", targets: ["WTHzAstronomy"])],
    targets: [
        .target(name: "ZenithAstronomy", exclude: ["ERFA/LICENSE"]),
        .target(name: "WTHzAstronomy", dependencies: ["ZenithAstronomy"]),
        .testTarget(name: "WTHzAstronomyTests", dependencies: ["WTHzAstronomy"])
    ]
)
