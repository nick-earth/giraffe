#!/bin/sh
# Checks when GitHub is asked about a signature and how its replies are read. Uses saved replies, never the network: ./Tests/github.sh
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Model.swift Sources/GitHubCheck.swift Tests/GitHub/main.swift -o build/github-test
build/github-test
