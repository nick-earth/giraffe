#!/bin/sh
# Checks the diff colouring in every language, and that no input can crash it or make it slow: ./Tests/syntax.sh
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" Sources/Syntax.swift Tests/Syntax/main.swift -o build/syntax-test
build/syntax-test
