# Security

Giraffe opens folders full of other people's repositories, so it treats every project it reads as untrusted.

## What Giraffe promises

- **It never changes a project.** It doesn't check out, commit, stash, reset or write to the index. The only thing it ever asks git to change is the remote-tracking branches, and only when you turn fetching on (it's off by default).
- **A project can't make it run a program.** Git settings inside a project (`.git/config`, worktree settings, `include.path`) can name programs: hooks, `core.fsmonitor`, `diff.external`, textconv drivers, credential helpers, `core.sshCommand`, signing programs and more. Giraffe switches these off for every git command it runs, and won't fetch a project whose settings name one. Only your own global and system git settings are allowed to name a program.
- **Reading never touches the network.** Reads run with `GIT_ALLOW_PROTOCOL=none`. Fetching allows only `https`, `http`, `ssh`, `git`, `file` and `codecommit`.
- **A huge or hostile project can't hang it.** Every git command has a time limit and an output limit, and anything it starts is stopped with it. Diffs are capped at 4 MB, files over 50 MB aren't compared, and links and pipes among untracked files aren't followed.
- **Signatures are checked only against keys you trust.** A project can't add its own trusted signers. If you turn on asking GitHub (it's off by default), its answer is shown as GitHub's, and never overrules a problem your Mac found. Once GitHub has verified a key for a committer, it isn't asked about other commits by the two for a day, and only if your Mac has checked those signatures itself.
- **Updates can't be faked.** Checking for updates is off until you say yes. An update replaces Giraffe only if it's signed with Giraffe's Developer ID (team SWL693359D), notarized by Apple, and newer than the copy you have.

`Tests/security.sh` builds projects that try each of these tricks and checks that none of them work.

## Reporting a problem

Please report security problems privately through GitHub's **Report a vulnerability** button on this repository's Security tab rather than in a public issue. Include the git version and a way to make the problem happen.
