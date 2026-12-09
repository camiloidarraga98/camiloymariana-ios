// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MercadoCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "MercadoCore", targets: ["MercadoCore"]),
        .executable(name: "catalog-read-check", targets: ["CatalogReadCheck"])
    ],
    targets: [
        .target(name: "MercadoCore", resources: [.copy("Resources/demo-catalog.json")]),
        .testTarget(name: "MercadoCoreTests", dependencies: ["MercadoCore"]),
        .executableTarget(name: "CatalogReadCheck", dependencies: ["MercadoCore"], path: "Tools/CatalogReadCheck")
    ]
)
