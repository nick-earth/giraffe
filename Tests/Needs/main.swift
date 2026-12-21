import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { failures += 1 } }

let now = Date(timeIntervalSince1970: 1_800_000_000)
func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
func branch(_ name: String, _ days: Double, upstream: String? = nil, push: Int = 0, pull: Int = 0) -> Ref {
    var ref = Ref(kind: .local, name: name, target: name, date: ago(days), subject: "")
    ref.upstream = upstream; ref.toPush = push; ref.toPull = pull
    return ref
}
func tree(_ branch: String?, files: Int = 0, edited: Double? = nil, operation: String? = nil, missing: Bool = false) -> Worktree {
    var t = Worktree(path: "/p/" + (branch ?? "detached"), branch: branch, isMain: branch == "main")
    t.changes = (0..<files).map { FileChange(path: "\($0)", status: "M") }
    t.lastEdit = edited.map(ago); t.operation = operation; t.missing = missing
    return t
}
func project(_ refs: [Ref], _ trees: [Worktree] = [], ahead: [String: Int] = [:], remotes: [String] = ["origin"], id: String = "p") -> Repo {
    var repo = Repo(id: id, path: "/" + id, name: id, group: "")
    repo.refs = refs; repo.worktrees = trees; repo.defaultBranch = "main"; repo.remotes = remotes
    repo.divergence = ahead.mapValues { Divergence(ahead: $0, behind: 0) }
    return repo
}
func found(_ repos: Repo...) -> [String] { Need.all(in: repos, now: now).map { "\($0.kind) \($0.place): \($0.detail)" } }

check(found(project([branch("main", 90, upstream: "origin/main")], [tree("main")])).isEmpty, "a clean, pushed, up-to-date project needs nothing, however old")
check(found(project([branch("main", 1)], [tree("main", files: 3, edited: 0.1)])) == ["uncommitted main: 3 files"], "uncommitted work")
check(found(project([branch("main", 1)], [tree("main", files: 1, edited: 40)])) == ["stale main: 1 file never committed"], "uncommitted for over a month is stale, and listed once")
check(found(project([branch("main", 1)], [tree("main", files: 1)])) == ["uncommitted main: 1 file"], "changes of unknown age aren't called stale")
check(found(project([branch("main", 1)], [tree("main", operation: "Rebasing")])) == ["uncommitted main: Rebasing"], "a half-done rebase counts without changed files")
check(found(project([branch("main", 1)], [tree("main", files: 2, edited: 1, missing: true)])).isEmpty, "a checkout that isn't there counts for nothing")
check(found(project([branch("main", 60, upstream: "origin/main", push: 2)], ahead: ["main": 2])) == ["unpushed main: 2 commits to push"], "main is never 'never merged'")
check(found(project([branch("a", 2, upstream: "origin/a", push: 1)], ahead: ["a": 4])) == ["unpushed a: 1 commit to push"], "commits to push")
check(found(project([branch("a", 2)], ahead: ["a": 4])) == ["unpushed a: 4 commits only on this Mac"], "a branch that was never pushed")
check(found(project([branch("a", 2)], ahead: ["a": 4], remotes: [])).isEmpty, "with no remote there's nowhere to push")
check(found(project([branch("a", 2, upstream: "origin/a")], ahead: ["a": 4])).isEmpty, "a pushed branch under way needs nothing")
check(found(project([branch("a", 45, upstream: "origin/a", push: 1)], ahead: ["a": 4])) == ["stale a: 4 commits never merged"], "a forgotten branch is stale, not also unpushed")
check(found(project([branch("a", 45, upstream: "origin/a")])).isEmpty, "a merged branch is never stale")
check(found(project([branch("main", 2, upstream: "origin/main", push: 1, pull: 3)])).sorted() == ["unpulled main: 3 commits to pull", "unpushed main: 1 commit to push"], "to push and to pull are both listed")

let two = Need.all(in: [project([branch("main", 5, pull: 1)], id: "old"), project([branch("main", 1, pull: 1)], id: "new")], now: now)
check(two.map(\.project) == ["new", "old"], "newest first across projects")
check(Set(two.map(\.id)).count == 2, "the same branch name in two projects stays two things")
print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
