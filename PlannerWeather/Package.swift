// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PlannerWeather",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "PlannerWeather", targets: ["PlannerWeather"])],
    targets: [
        .target(name: "PlannerWeather"),
        .testTarget(name: "PlannerWeatherTests", dependencies: ["PlannerWeather"])
    ]
)
