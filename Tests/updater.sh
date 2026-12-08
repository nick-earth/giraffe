#!/bin/sh
# Checks that only a real, newer Giraffe can update Giraffe: ./Tests/updater.sh
# Needs build/Giraffe.app (./build.sh) for the signature checks. The newest published Giraffe.zip is downloaded from
# GitHub so updates are also checked against a real signed, notarized release; without network those checks are skipped.
set -e
cd "$(dirname "$0")/.."
[ -d build/Giraffe.app ] || ./build.sh
B="$(mktemp -d)"
trap 'rm -rf "$B"' EXIT
cp Sources/Updater.swift Sources/UpdateWindow.swift Tests/Updater/main.swift "$B/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" "$B"/*.swift -o build/updater-test
ZIP=""
if curl -fsSL --max-time 60 -o build/published.zip https://github.com/nick-earth/giraffe/releases/latest/download/Giraffe.zip; then ZIP=build/published.zip; fi
build/updater-test "$B/work" $ZIP
