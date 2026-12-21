import Foundation

/// Something in a project that's waiting for you: work that isn't committed, pushed, pulled or merged yet.
struct Need: Identifiable, Equatable {
    enum Kind: CaseIterable { case uncommitted, unpushed, unpulled, stale }
    var kind: Kind
    /// The project's id and name.
    var repo: String
    var project: String
    /// The branch it's on, or the label of a checkout without one.
    var place: String
    /// The checkout it's in, when it's uncommitted work.
    var worktree: String?
    var detail: String
    var date: Date?
    var id: String { "\(repo)|\(worktree ?? "")|\(place)|\(detail)" }

    /// Untouched for this long, unfinished work is more likely forgotten than under way.
    static let staleAfter: TimeInterval = 30 * 86400

    /// Everything waiting in these projects, newest first within each kind.
    static func all(in repos: [Repo], now: Date = Date()) -> [Need] {
        func old(_ date: Date?) -> Bool { date.map { now.timeIntervalSince($0) > staleAfter } ?? false }
        var needs: [Need] = []
        for repo in repos {
            func add(_ kind: Kind, _ place: String, _ detail: String, _ date: Date?, worktree: String? = nil) {
                needs.append(Need(kind: kind, repo: repo.id, project: repo.name, place: place, worktree: worktree, detail: detail, date: date))
            }
            for tree in repo.worktrees where !tree.missing && (tree.isDirty || tree.operation != nil) {
                let files = tree.isDirty ? plural(tree.changes.count, "file") : nil
                add(old(tree.lastEdit) ? .stale : .uncommitted, tree.label,
                    [tree.operation, files.map { old(tree.lastEdit) ? $0 + " never committed" : $0 }].compactMap { $0 }.joined(separator: ", "),
                    tree.lastEdit, worktree: tree.path)
            }
            for ref in repo.locals {
                if ref.toPull > 0 { add(.unpulled, ref.name, plural(ref.toPull, "commit") + " to pull", ref.date) }
                let ahead = ref.name == repo.defaultBranch ? 0 : repo.divergence[ref.name]?.ahead ?? 0
                if ahead > 0, old(ref.date) {
                    add(.stale, ref.name, plural(ahead, "commit") + " never merged", ref.date)
                } else if ref.toPush > 0 {
                    add(.unpushed, ref.name, plural(ref.toPush, "commit") + " to push", ref.date)
                } else if ahead > 0, ref.upstream == nil, !repo.remotes.isEmpty {
                    add(.unpushed, ref.name, plural(ahead, "commit") + " only on this Mac", ref.date)
                }
            }
        }
        return needs.sorted { ($0.date ?? .distantPast, $1.id) > ($1.date ?? .distantPast, $0.id) }
    }
}
