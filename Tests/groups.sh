#!/bin/sh
# Checks the sidebar's groups: every project shows exactly once, and no saved settings can break them: ./Tests/groups.sh
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Groups.swift Tests/Groups/main.swift -o build/groups-test
build/groups-test
