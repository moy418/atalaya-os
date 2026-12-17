// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AtalayaKit",
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17)],
    products: [
        .library(name: "AtalayaKit", targets: ["AtalayaKit"])
    ],
    targets: [
        .target(name: "AtalayaKit"),
        .testTarget(name: "AtalayaKitTests", dependencies: ["AtalayaKit"],
                    resources: [.copy("Resources/protocolo-v1.json")])
    ]
)
