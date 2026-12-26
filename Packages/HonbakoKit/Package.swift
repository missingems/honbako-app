// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HonbakoKit",
    platforms: [
        .iOS("18.0"),
        .macOS("15.0")
    ],
    products: [
        .library(name: "HonbakoKit", targets: ["HonbakoKit"])
    ],
    targets: [
        .target(name: "HonbakoKit"),
        .testTarget(name: "HonbakoKitTests", dependencies: ["HonbakoKit"])
    ]
)
