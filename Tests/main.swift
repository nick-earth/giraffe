import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   " : "  FAIL ", what); if !ok { failures += 1 } }

/// Walks the drawn lines and confirms every commit really connects to its parents.
func verify(_ g: GraphLayout, _ name: String) {
    var bad: [String] = []
    for (i, row) in g.rows.enumerated() {
        let cols = row.through.map(\.col) + [row.col]
        if Set(cols).count != cols.count { bad.append("row \(i): node sits on another line") }
        for line in row.through where !(i > 0) { _ = line; bad.append("row 0 has a line from nowhere") }
        // lines leaving row i must all arrive in row i+1, and none may appear from nothing
        if i + 1 < g.rows.count {
            let out = Set(row.through.map(\.col) + (row.bottom.map { [$0.col] } ?? []) + row.splits.map(\.col))
            let n = g.rows[i + 1]
            let into = Set(n.through.map(\.col) + (n.top.map { [$0.col] } ?? []) + n.joins.map(\.col))
            if out != into { bad.append("row \(i): leaves \(out.sorted()) but \(into.sorted()) arrive") }
        }
        // follow each parent
        for (n, p) in row.commit.parents.enumerated() {
            guard let target = g.index[p] else { continue }
            if target <= i { bad.append("row \(i): parent above child"); continue }
            let starts = n == 0 ? [row.col] : row.splits.map(\.col)
            let found = starts.contains { col in
                var r = i + 1
                while r < target { if !g.rows[r].through.contains(where: { $0.col == col }) && g.rows[r].col != col { return false }; r += 1 }
                let t = g.rows[target]
                return t.top?.col == col || t.joins.contains { $0.col == col }
            }
            if !found { bad.append("row \(i) \(row.commit.subject.prefix(30)): no line to parent \(p.prefix(7))") }
        }
    }
    check(bad.isEmpty, "\(name): \(g.rows.count) rows, \(g.laneCount) lanes" + (bad.isEmpty ? "" : " — " + bad.prefix(4).joined(separator: "; ")))
}

let args = CommandLine.arguments
let root = args[1]
if args.contains("--signature") {   // used by Tests/signing.sh
    let s = RepoReader.signature(of: args.last!, in: root)
    print(s.kind, s.verdict, s.signer.isEmpty ? "-" : s.signer, s.key.isEmpty ? "-" : "key")
    exit(0)
}
if args.contains("--fetch") {   // used by Tests/fetch.sh
    let remotes = (Git.text(["remote"], in: root) ?? "").split(separator: "\n").map(String.init)
    let t = Date()
    var seen: [Fetcher.Progress] = []
    let problem = Fetcher.run(root, remotes) { seen.append($0) }
    print(problem.map { "problem: \($0)" } ?? "fetched", "(\(Int(-t.timeIntervalSinceNow))s)")
    let numbers = seen.compactMap(\.fraction)
    if args.contains("-v") { print("progress:", seen.count, "steps, reached", Int((numbers.last ?? 0) * 100), numbers == numbers.sorted() ? "rising" : "BACKWARDS") }
    exit(0)
}
if args.contains("--distances") {   // used by Tests/security.sh
    let repo = RepoReader.summary(Scanner.repositories(under: root)[0])
    let wrong = repo.locals.filter { ref in
        let n = (Git.text(["rev-list", "--left-right", "--count", "\(repo.trunkTip!)...\(ref.target)"], in: repo.id) ?? "").split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        return n.count != 2 || repo.divergence[ref.name] != Divergence(ahead: n[1], behind: n[0])
    }
    let again = RepoReader.readDivergence(repo) == repo.divergence
    exit(wrong.isEmpty && again && repo.locals.count > 12 ? 0 : 1)
}
if args.contains("--status") {   // used by Tests/status.sh, on a project with an uncommitted change
    let place = Scanner.repositories(under: root)[0]
    let dirty = RepoReader.summary(place)
    var clean = dirty
    for i in clean.worktrees.indices { clean.worktrees[i].changes = []; clean.worktrees[i].lastEdit = nil }
    check(dirty.worktrees.first?.isDirty == true, "the project has a change to see")
    check(dirty.newlyDirty(since: clean), "a clean checkout that gains changes counts as newly dirty")
    check(!dirty.newlyDirty(since: dirty), "one that already had changes doesn't")
    check(!clean.newlyDirty(since: dirty), "nor does one that was cleaned up")
    // With the index unreadable git status fails, and the last reading should stand rather than look clean.
    let index = place.gitDir + "/index"
    chmod(index, 0)
    check(RepoReader.summary(place, previous: dirty).worktrees.first?.changes == dirty.worktrees.first?.changes, "a failed status keeps what was there")
    check(RepoReader.summary(place).worktrees.first?.isDirty == false, "with nothing to go on, it shows nothing")
    chmod(index, 0o644)
    exit(failures == 0 ? 0 : 1)
}
let start = Date()
let found = Scanner.repositories(under: root)
print("Found \(found.count) in \(Int(-start.timeIntervalSinceNow * 1000))ms")
for f in found {
    let t = Date()
    let repo = RepoReader.summary(f)
    let ms = Int(-t.timeIntervalSinceNow * 1000)
    let g = RepoReader.graph(repo, limit: 20000)
    verify(g, repo.name)
    verify(repo.mini, repo.name + " (mini)")
    print("        \(repo.group)|\(repo.currentLabel) default=\(repo.defaultBranch ?? "-") local=\(repo.locals.count) wt=\(repo.worktrees.count) dirty=\(repo.dirtyCount) unmerged=\(repo.unmerged.map(\.name)) stash=\(repo.stashes.count) op=\(repo.worktrees.compactMap(\.operation)) claude=\(repo.claudeSeen?.ago ?? "-") \(ms)ms \(repo.failure ?? "")")
    if args.contains("-v") {
        for (i, r) in g.rows.prefix(40).enumerated() {
            print("   \(i) col\(r.col) s\(r.strand)c\(g.strands[r.strand].color) th\(r.through.map(\.col)) j\(r.joins.map(\.col)) sp\(r.splits.map(\.col)) \(r.refs.map(\.name)) \(r.commit.subject)")
            let files = RepoReader.files(of: r.commit, in: repo)
            print("        files: " + files.map { "\($0.status)\($0.path)+\($0.additions ?? -1)-\($0.deletions ?? -1)" }.prefix(5).joined(separator: " ")
                  + " | diff lines: \(files.first.map { RepoReader.diff(of: $0, commit: r.commit, in: repo).lines.count } ?? 0)")
        }
    }
}
print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
