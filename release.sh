#!/bin/sh
# ./release.sh 1.0.1   tags what's on main as v1.0.1 (a signed tag) and pushes it. GitHub Actions then builds, signs and
# notarizes Giraffe, records where the files came from, and makes a draft release (.github/workflows/release.yml).
# Approve the run on GitHub, read the draft, and publish it there.
#
# It only tags what's committed and pushed, so the download always matches the code people can read.
set -e
cd "$(dirname "$0")"
VERSION="$1"
TAG="v$VERSION"
echo "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "Usage: ./release.sh 1.0.1  (major.minor.patch)" >&2; exit 1; }

[ "$(git branch --show-current)" = main ] || { echo "Release from main." >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit or stash your changes first." >&2; exit 1; }
git fetch --quiet origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse @{u})" ] || { echo "Push first: this branch and origin differ." >&2; exit 1; }
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && { echo "$TAG already exists." >&2; exit 1; }

git tag -s "$TAG" -m "Giraffe $VERSION"
git push origin "$TAG"
echo "Tagged $TAG. Follow the build here, and approve it when asked:"
echo "  https://github.com/nick-earth/giraffe/actions/workflows/release.yml"
