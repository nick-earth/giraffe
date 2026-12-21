#!/bin/sh
# Checks what the Needs You page lists, and that nothing is listed twice or for no reason: ./Tests/needs.sh
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Model.swift Sources/Needs.swift Tests/Needs/main.swift -o build/needs-test
build/needs-test
