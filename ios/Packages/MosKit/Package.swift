// swift-tools-version: 5.9
import PackageDescription

// The pure targets (MosFusion, MosCoachCore, MosMapCore, protocol part of MosBLE) build on every platform.
// Targets that need Apple frameworks or MapLibre exist only when the manifest runs on macOS.
var products: [Product] = [
    .library(name: "MosFusion", targets: ["MosFusion"]),
    .library(name: "MosCoachCore", targets: ["MosCoachCore"]),
    .library(name: "MosBLE", targets: ["MosBLE"]),
    .library(name: "MosMapCore", targets: ["MosMapCore"]),
]
var dependencies: [Package.Dependency] = []
var targets: [Target] = [
    .target(name: "MosFusion"),
    .target(name: "MosCoachCore", dependencies: ["MosFusion", "MosMapCore"]),
    .target(name: "MosBLE", dependencies: ["MosFusion"]),
    .target(name: "MosMapCore", dependencies: ["MosFusion"]),
    .testTarget(name: "MosFusionTests", dependencies: ["MosFusion", "MosBLE"]),
    .testTarget(name: "MosCoachCoreTests", dependencies: ["MosCoachCore", "MosFusion", "MosMapCore"]),
]

#if os(macOS)
products += [
    .library(name: "MosCoach", targets: ["MosCoach"]),
    .library(name: "MosMap", targets: ["MosMap"]),
    .library(name: "MosVideo", targets: ["MosVideo"]),
    .library(name: "MosStore", targets: ["MosStore"]),
]
dependencies.append(.package(url: "https://github.com/maplibre/maplibre-gl-native-distribution", from: "6.10.0"))
targets += [
    .target(name: "MosCoach", dependencies: ["MosCoachCore"]),
    .target(name: "MosMap", dependencies: [
        "MosFusion",
        "MosMapCore",
        .product(name: "MapLibre", package: "maplibre-gl-native-distribution", condition: .when(platforms: [.iOS])),
    ]),
    .target(name: "MosVideo", dependencies: ["MosFusion", "MosMapCore"]),
    .target(name: "MosStore", dependencies: ["MosFusion", "MosCoachCore"]),
]
#endif

let package = Package(
    name: "MosKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: products,
    dependencies: dependencies,
    targets: targets
)
