#!/bin/bash
# A failed or half-way status read doesn't make uncommitted changes flicker: Tests/status.sh <empty folder>. Run ./test.sh first.
T="$(cd "$(dirname "$0")/.." && pwd)/build/giraffe-test"; mkdir -p "$1"; cd "$1" || exit 1
git init -q p && cd p && echo a > a && git add a && git -c user.name=t -c user.email=t@t commit -qm a && echo b >> a && cd ..
"$T" "$PWD/p" --status
