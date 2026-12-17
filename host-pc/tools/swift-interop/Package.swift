// swift-tools-version:5.9
import PackageDescription

// Interop harness built from the real AtalayaKit sources in this repo (run on a Mac: swift run).
let package = Package(
    name: "AtalayaInterop",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../../apple/Packages/AtalayaKit")],
    targets: [.executableTarget(name: "AtalayaInterop", dependencies: [.product(name: "AtalayaKit", package: "AtalayaKit")])]
)
