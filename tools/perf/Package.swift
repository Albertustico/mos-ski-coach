// swift-tools-version: 5.9
import Foundation
import PackageDescription

// Measures the parts of MosKit that work on long recordings. Not part of the app, see README.md.
// ALTO_MOSKIT points to another copy of the package, to compare two versions with the same inputs. ALTO_BEFORE=1 for one up to 0aa8d76:
// what the app did then is measured in place of the types that came later.
let environment = ProcessInfo.processInfo.environment
let kit = environment["ALTO_MOSKIT"] ?? "../../ios/Packages/MosKit"
let before: [SwiftSetting] = environment["ALTO_BEFORE"] == nil ? [] : [.define("BEFORE")]

let package = Package(
    name: "perf",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "MosKit", path: kit)],
    targets: [.executableTarget(name: "perf", dependencies: [
        .product(name: "MosFusion", package: "MosKit"),
        .product(name: "MosMapCore", package: "MosKit"),
        .product(name: "MosCoachCore", package: "MosKit"),
    ], swiftSettings: before)]
)
