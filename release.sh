#!/bin/sh
# ./release.sh 1.0.1   tags what's on main as v1.0.1 (a signed tag) and pushes it. GitHub Actions then builds, signs and
# notarizes Giraffe, records where the files came from, and makes a draft release (.github/workflows/release.yml).
# Approve the run on GitHub, read the draft, and publish it there.
#
# It only tags what's committed and pushed, so the download always matches the code people can read, and only once the
# tests have passed on GitHub.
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

# The tests must have passed on GitHub for this code. Commits that only change words or pictures aren't tested (the same
# list as paths-ignore in .github/workflows/check.yml), so for those it's the commit before that counts.
COMMIT="$(git rev-parse HEAD)"
while :; do
  RUN="$(gh run list --workflow check.yml --branch main --event push --commit "$COMMIT" --limit 1 --json status,conclusion,url \
    --jq '.[] | "\(.status) \(.conclusion) \(.url)"')" || { echo "Couldn't ask GitHub whether the tests passed." >&2; exit 1; }
  [ -z "$RUN" ] || break
  CHANGED="$(git diff --name-only "$COMMIT^" "$COMMIT" -- . ':(exclude,glob)**/*.md' ':(exclude)docs' ':(exclude)LICENSE' ':(exclude).github/FUNDING.yml')"
  [ -z "$CHANGED" ] || { echo "The tests haven't run for $(git log -1 --format='%h (%s)' "$COMMIT"). If it was only just pushed, try again in a minute." >&2; exit 1; }
  COMMIT="$(git rev-parse "$COMMIT^")"
done
case "$RUN" in
  "completed success "*) echo "Tests passed: ${RUN##* }" ;;
  completed*) echo "The tests didn't pass, so nothing was tagged: ${RUN##* }" >&2; exit 1 ;;
  *) echo "The tests are still running. Try again when they've passed: ${RUN##* }" >&2; exit 1 ;;
esac

git tag -s "$TAG" -m "Giraffe $VERSION"
git push origin "$TAG"
echo "Tagged $TAG. Follow the build here, and approve it when asked:"
echo "  https://github.com/nick-earth/giraffe/actions/workflows/release.yml"
