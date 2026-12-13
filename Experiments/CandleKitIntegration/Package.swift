// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "QihuiCandleKitIntegration",
    platforms: [.macOS(.v14), .iOS("18.0")],
    dependencies: [
        .package(url: "https://github.com/LalanaChami/CandleKit.git",
                 revision: "834f5618578757da9095c6ed11bb91e20476cb4e")
    ],
    targets: [
        .target(name: "NativeBridge", dependencies: [
            .product(name: "CandleKitCore", package: "CandleKit")
        ]),
        .testTarget(name: "NativeBridgeTests", dependencies: ["NativeBridge",
            .product(name: "CandleKitCore", package: "CandleKit")
        ])
    ]
)
