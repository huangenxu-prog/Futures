// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "CTALib",
    platforms: [.iOS("18.0"), .macOS(.v13)],
    products: [.library(name: "CTALib", targets: ["CTALib"])],
    targets: [.target(name: "CTALib", publicHeadersPath: "include",
                      cSettings: [.headerSearchPath("private")],
                      linkerSettings: [.linkedLibrary("m", .when(platforms: [.linux]))])]
)
