<p align="center"><img src="docs/icon.png" width="128" alt="Giraffe icon"></p>

<h1 align="center">Giraffe</h1>

<p align="center">A read-only git graph for all your projects, for the Mac.</p>

<p align="center">
  <a href="https://github.com/nick-earth/giraffe/releases/latest"><img src="https://img.shields.io/github/v/release/nick-earth/giraffe?label=download&color=d98a08" alt="Latest release"></a>
  <a href="https://github.com/nick-earth/giraffe/actions/workflows/check.yml"><img src="https://github.com/nick-earth/giraffe/actions/workflows/check.yml/badge.svg" alt="Tests"></a>
  <a href="https://github.com/nick-earth/giraffe/attestations"><img src="https://img.shields.io/badge/build-attested-2ea44f" alt="Build attested"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-555" alt="macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-555" alt="MIT licence"></a>
  <a href="https://github.com/sponsors/nick-earth"><img src="https://img.shields.io/badge/sponsor-GitHub-db61a2?logo=githubsponsors&logoColor=white" alt="Sponsor on GitHub"></a>
  <a href="https://ko-fi.com/nickearth"><img src="https://img.shields.io/badge/Ko--fi-support-FF5E5B?logo=ko-fi&logoColor=white" alt="Support on Ko-fi"></a>
</p>

![A project's graph](docs/graph.png)

Point Giraffe at your projects folder to see every repository, branch and worktree in one window. It never changes anything, so it's safe to leave open while you or your coding agents work.

## What it shows

- **The graph.** Every branch, worktree, stash and tag of a project, with uncommitted changes at the top. Click a branch to light it up on its own, and choose whether remote branches and tags are shown.
- **Commits and diffs.** Who wrote a commit, what it changed as a folder tree, and each file's diff with its code coloured.
- **Needs You.** Everything uncommitted, not pushed, waiting to be pulled or going stale, across all your projects. Click a line to go there.
- **Groups.** Sort projects into groups with a name, colour and icon by dragging them in the sidebar, and switch back to one plain list whenever you like.
- **Fetching.** By hand, or automatically if you turn it on. The line along the bottom says when a project was last fetched and when it's next. New commits unfold into the graph and glow until you've seen them.
- **Signatures.** Whether a signed commit is verified by the keys on this Mac and, if you turn it on, by GitHub.
- **Coding agents.** Projects and worktrees where Claude Code is working are marked.

Press ⌘K to jump to any project or branch, and ⌘0 for Needs You. Settings are behind the gear at the bottom of the sidebar, or ⌘,.

## Install

Download `Giraffe.dmg` from [giraffe.nick.earth](https://giraffe.nick.earth) or the [latest release](https://github.com/nick-earth/giraffe/releases/latest), open it and drag Giraffe to Applications. Needs macOS 14 or later.

Giraffe is signed with a Developer ID and notarized by Apple, so it opens without a security warning.

## Updates

On its second launch Giraffe asks whether to check for updates. If you say yes, it looks once a day; you can change that, or check now, in the Giraffe menu. When there's a new version it shows what's new and installs it with one click, but only if the download is signed with Giraffe's Developer ID, notarized by Apple and newer than the copy you have.

## Privacy

Giraffe collects nothing: no accounts, analytics or tracking. It only goes online to check for updates, if you allow it, to run `git fetch`, and to ask GitHub about the signed commits you view. The last two are off unless you turn them on. See the [privacy page](https://giraffe.nick.earth/privacy).

## Check a download

Every release is built from its tag by GitHub Actions, never on a personal Mac, and GitHub records which commit and workflow made each file. To check that a download came from this repository's code:

```bash
gh attestation verify Giraffe.dmg --repo nick-earth/giraffe
```

Each release's notes also list the files' SHA-256 checksums.

## Build

```bash
./build.sh           # build/Giraffe.app
./build.sh install   # build and copy to /Applications
```

Needs the Command Line Tools (`xcode-select --install`). With Xcode 26 or later installed too, the icon also gets its dark and tinted versions for macOS 26.

The pictures in this README are of pretend, giraffe-themed projects (`Tools/demo.sh`), taken by `./build.sh snapshot` (see `Tools/Snapshot.swift`).

## Test

```bash
./test.sh ~/Developer                   # read every project in a folder
bash Tests/security.sh "$(mktemp -d)"   # projects that try to make Giraffe run something
./Tests/syntax.sh                       # code colouring in every language, and that no file can break it
./Tests/groups.sh                       # sidebar groups: nothing gets lost, and bad settings can't break them
./Tests/github.sh                       # asking GitHub about signatures, with made-up replies
./Tests/needs.sh                        # the Needs You page: what counts, and nothing twice
./Tests/updater.sh                      # only a real, newer, signed and notarized Giraffe can update Giraffe
```

`Tests/fetch.sh`, `Tests/signing.sh` and `Tests/status.sh` work the same way as `security.sh`, each in an empty folder. GitHub runs all of them on every pull request and every push to `main`, and scans the code with CodeQL.

## Release

Changes go in through pull requests. To release what's on `main`:

```bash
./release.sh 1.0.3
```

This tags `v1.0.3` and pushes the tag. GitHub Actions then asks for the release to be approved, builds Giraffe, signs it, has Apple notarize it, records where the files came from and makes a draft release with `Giraffe.dmg` (for people) and `Giraffe.zip` (for the updater). Read the draft and publish it on GitHub.

Versions are `major.minor.patch`; the build number is the number of commits, so it only goes up. The draft's notes list the pull requests merged since the last release, and that list is the "What's new" people see in the update window, so give pull requests titles written for the people who use Giraffe.

## Security

Giraffe treats every project it opens as untrusted. See [SECURITY.md](SECURITY.md).

## Licence

[MIT](LICENSE)
