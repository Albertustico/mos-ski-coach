#!/usr/bin/env bash
# Runs the real SensorManager.swift on Linux against an artificial CoreBluetooth. usage: run.sh <empty work folder>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); src="$here/../../../ios/Packages/MosKit/Sources"; w=${1:?work folder}
mkdir -p "$w"/Sources/{MosFusion,MosBLE,CoreBluetooth,sim}
cp "$src"/MosFusion/*.swift "$w/Sources/MosFusion/"
cp "$src"/MosBLE/*.swift "$w/Sources/MosBLE/"
sed -i '1s/^#if os(iOS)$/#if true/' "$w/Sources/MosBLE/SensorManager.swift"
head -1 "$w/Sources/MosBLE/SensorManager.swift" | grep -qx '#if true'    # otherwise nothing would be tested
cp "$here/CB.swift" "$w/Sources/CoreBluetooth/"
cp "$here/main.swift" "$w/Sources/sim/"
cat > "$w/Package.swift" <<'P'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "sim", targets: [
    .target(name: "MosFusion"), .target(name: "CoreBluetooth"),
    .target(name: "MosBLE", dependencies: ["MosFusion", "CoreBluetooth"]),
    .executableTarget(name: "sim", dependencies: ["MosBLE", "MosFusion", "CoreBluetooth"])
], swiftLanguageVersions: [.v5])
P
cd "$w" && swift run sim
