#!/bin/sh
# Checks the engine against every project in a folder: ./test.sh [folder] [-v]
set -e
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" Sources/Model.swift Sources/Git.swift Sources/GitHubCheck.swift Sources/GraphLayout.swift Tests/main.swift -o build/giraffe-test
build/giraffe-test "${1:-$HOME/Developer}" $2
