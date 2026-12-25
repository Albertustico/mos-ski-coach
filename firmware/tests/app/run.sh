#!/usr/bin/env bash
# run.sh <MosKit/Sources of the app version> <empty work folder> <dump>...
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); src=$1; w=$2; shift 2
mkdir -p "$w"/Sources/{MosFusion,MosBLE,read}
cp "$src"/MosFusion/*.swift "$w/Sources/MosFusion/"; cp "$src"/MosBLE/*.swift "$w/Sources/MosBLE/"
cp "$here/main.swift" "$w/Sources/read/"
cat > "$w/Package.swift" <<'P'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "read", targets: [
    .target(name: "MosFusion"), .target(name: "MosBLE", dependencies: ["MosFusion"]),
    .executableTarget(name: "read", dependencies: ["MosBLE", "MosFusion"])
], swiftLanguageVersions: [.v5])
P
cd "$w" && swift run read "$@"
