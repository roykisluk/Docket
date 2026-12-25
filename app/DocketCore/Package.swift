// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DocketCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "DocketCore", targets: ["DocketCore"])],
    targets: [
        .target(name: "DocketCore"),
        .testTarget(name: "DocketCoreTests", dependencies: ["DocketCore"]),
    ]
)
