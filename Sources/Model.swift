import Foundation

enum CommitKind: Equatable {
    case commit
    /// Uncommitted changes in the checkout at this path.
    case wip(worktree: String)
    case stash(name: String)
}

struct Commit: Identifiable, Equatable {
    var id: String
    var parents: [String]
    var author = ""
    var email = ""
    var date: Date
    var subject: String
    var byClaude = false
    var kind: CommitKind = .commit

    var isCommit: Bool { kind == .commit }
    var isMerge: Bool { kind == .commit && parents.count > 1 }
}

/// Commits that turned up on the remote and haven't been looked at yet.
struct Arrival: Equatable {
    var count: Int
    /// Most recent first.
    var authors: [String]
    var branches: [String]
    var ids: Set<String>

    var text: String {
        let who = switch authors.count {
        case 0: ""
        case 1: " from \(authors[0])"
        case 2: " from \(authors[0]) and \(authors[1])"
        default: " from \(authors[0]) and \(authors.count - 1) others"
        }
        let place = branches.count == 1 ? " on \(branches[0])" : branches.count > 1 ? " on \(branches.count) branches" : ""
        return plural(count, "new commit") + who + place
    }
}

/// The key a commit was signed with, and what this Mac makes of it.
struct Signature: Equatable {
    enum Kind: String { case none, ssh = "SSH", pgp = "GPG", x509 = "X.509" }
    enum Verdict { case good, untrusted, unchecked, expired, revoked, bad }
    var kind = Kind.none
    var verdict = Verdict.unchecked
    var signer = ""
    var key = ""
    /// The committer's email, as written in the commit. The signature covers it.
    var email = ""
}

enum RefKind: Equatable { case local, remote, tag }

struct Ref: Identifiable, Equatable {
    var kind: RefKind
    /// "main", "origin/main" or "v1.0".
    var name: String
    var target: String
    var date: Date
    var subject: String
    var upstream: String?
    var upstreamGone = false
    var toPush = 0
    var toPull = 0

    var id: String { "\(kind):\(name)" }
    /// The name without its remote: "origin/feature/x" gives "feature/x".
    var shortName: String {
        guard kind == .remote, let slash = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: slash)...])
    }
}

struct FileChange: Identifiable, Equatable {
    var path: String
    var oldPath: String?
    /// M, A, D, R, C, T, U (conflict) or ? (untracked).
    var status: Character
    var additions: Int?
    var deletions: Int?
    var id: String { path }
}

struct Worktree: Identifiable, Equatable {
    var path: String
    var head: String?
    var branch: String?
    var isMain: Bool
    var changes: [FileChange] = []
    var lastEdit: Date?
    /// When a Claude Code session in this folder last wrote to its transcript.
    var claudeSeen: Date?
    /// "Rebasing", "Merging" and so on, when git is part-way through something.
    var operation: String?
    /// The branch being rebased; git detaches HEAD while that happens.
    var rebasing: String?
    var missing = false

    var id: String { path }
    var isDirty: Bool { !changes.isEmpty }
    var folder: String { (path as NSString).lastPathComponent }
    var label: String { branch ?? rebasing ?? "detached at \(head?.prefix(7) ?? "nothing")" }
    var wipID: String { "wip:" + path }
}

extension Repo {
    /// Checkouts that were clean before and have changes now. Editors and tools save by writing a
    /// temporary file and renaming it, and a status read in between sees a change that's gone a moment later.
    func newlyDirty(since old: Repo) -> Bool {
        worktrees.contains { tree in
            tree.isDirty && old.worktrees.contains { $0.path == tree.path && !$0.missing && !$0.isDirty }
        }
    }
}

struct Divergence: Equatable { var ahead: Int; var behind: Int }

struct Repo: Identifiable, Equatable {
    /// The shared .git directory, which every worktree has in common.
    var id: String
    var path: String
    var name: String
    /// Parent folder, shown when the project is nested below the chosen folder.
    var group: String
    var refs: [Ref] = []
    var worktrees: [Worktree] = []
    var defaultBranch: String?
    /// Commit at the tip of the trunk (the further ahead of main and origin/main).
    var trunkTip: String?
    var divergence: [String: Divergence] = [:]
    var stashes: [Commit] = []
    var lastActivity: Date?
    /// Configured remotes, usually just "origin".
    var remotes: [String] = []
    /// When anything last fetched. Nil if there's no record of it.
    var lastFetch: Date?
    var failure: String?

    /// Commits fetched from the remote that local branches don't have yet.
    var toPull: Int { locals.reduce(0) { $0 + $1.toPull } }
    var locals: [Ref] { refs.filter { $0.kind == .local } }
    var dirtyCount: Int { worktrees.reduce(0) { $0 + $1.changes.count } }
    var mainWorktree: Worktree? { worktrees.first(where: \.isMain) ?? worktrees.first { $0.branch == defaultBranch } ?? worktrees.first }
    var claudeSeen: Date? { worktrees.compactMap(\.claudeSeen).max() }

    func worktree(for branch: String) -> Worktree? { worktrees.first { $0.branch == branch } }

    /// Branches holding commits that the trunk doesn't have.
    var unmerged: [Ref] {
        locals.filter { $0.name != defaultBranch && (divergence[$0.name]?.ahead ?? 0) > 0 }
    }

    var currentLabel: String {
        guard let main = mainWorktree else { return "bare repository" }
        return main.label
    }
}

extension Date {
    /// "now", "5m", "3h", "2d", "6w", "8mo", "2y"
    var short: String {
        let s = max(0, -timeIntervalSinceNow)
        switch s {
        case ..<60: return "now"
        case ..<3600: return "\(Int(s / 60))m"
        case ..<86400: return "\(Int(s / 3600))h"
        case ..<(86400 * 14): return "\(Int(s / 86400))d"
        case ..<(86400 * 60): return "\(Int(s / 604800))w"
        case ..<(86400 * 365): return "\(Int(s / 2629800))mo"
        default: return "\(Int(s / 31557600))y"
        }
    }
    var ago: String { short == "now" ? "just now" : short + " ago" }
}

func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
    "\(n.formatted()) \(n == 1 ? one : many ?? one + "s")"
}
