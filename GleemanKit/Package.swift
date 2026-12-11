// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GleemanKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "GleemanKit", targets: ["GleemanKit"])],
    targets: [
        .target(name: "GleemanKit"),
        .testTarget(name: "GleemanKitTests", dependencies: ["GleemanKit"]),
    ]
)
