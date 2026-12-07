// swift-tools-version: 5.10
import PackageDescription

var targets: [Target] = [
    .target(name: "FactoryCore"),
    .testTarget(name: "FactoryCoreTests", dependencies: ["FactoryCore"])
]
var products: [Product] = []
#if os(macOS)
targets.append(.executableTarget(name: "SoftwareFactory", dependencies: ["FactoryCore"]))
targets.append(.testTarget(name: "SoftwareFactoryTests", dependencies: ["SoftwareFactory", "FactoryCore"]))
products.append(.executable(name: "SoftwareFactory", targets: ["SoftwareFactory"]))
#endif

let package = Package(
    name: "SoftwareFactory",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
