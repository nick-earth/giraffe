import Foundation

/// Assigns every commit a lane. The trunk always owns lane 0, and a lane keeps its
/// colour for as long as it lives, so a branch can be followed by eye.
struct GraphLayout: Equatable {
    struct Strand: Equatable {
        /// Index into the palette; -1 is the trunk.
        var color: Int
        /// False once the line has been merged into something else.
        var live: Bool
    }
    struct Line: Equatable { var col: Int; var strand: Int; var dashed: Bool }
    struct Row: Equatable {
        var commit: Commit
        var col: Int
        var strand: Int
        var refs: [Ref] = []
        /// The line entering the node from above, in its own lane.
        var top: Line?
        /// The line leaving the node downwards, in its own lane.
        var bottom: Line?
        var through: [Line] = []
        /// Lines from above that end at this node (branches that start here).
        var joins: [Line] = []
        /// Lines leaving this node into another lane (what a merge brought in).
        var splits: [Line] = []
    }

    static let colors = 8
    static let trunk = 0

    var rows: [Row] = []
    var strands: [Strand] = []
    var laneCount = 1
    var truncated = false
    var index: [String: Int] = [:]

    init() {}

    init(commits: [Commit], repo: Repo, refs: [Ref], truncated: Bool) {
        self.truncated = truncated
        var refsAt: [String: [Ref]] = [:]
        for ref in refs { refsAt[ref.target, default: []].append(ref) }
        for (i, c) in commits.enumerated() { index[c.id] = i }

        // The trunk: first parents all the way down from the tip.
        var trunkSet = Set<String>()
        var step = repo.trunkTip
        while let id = step, let i = index[id], trunkSet.insert(id).inserted { step = commits[i].parents.first }
        let trunkShown = !trunkSet.isEmpty
        strands = [Strand(color: -1, live: true)]

        struct Lane { var expects: String; var strand: Int; var dashed: Bool; var visible: Bool }
        var lanes: [Lane?] = trunkShown
            ? [Lane(expects: repo.trunkTip!, strand: GraphLayout.trunk, dashed: false, visible: false)] : []
        var freedAt: [Int: Int] = [:]
        var trunkWipPlaced = false

        func name(of commit: Commit) -> String? {
            if case .wip(let path) = commit.kind { return repo.worktrees.first { $0.path == path }?.branch }
            // A stash usually sits on a branch's tip and leads into its line.
            var here = refsAt[commit.id] ?? []
            if case .stash = commit.kind, let base = commit.parents.first { here = refsAt[base] ?? [] }
            return (here.first { $0.kind == .local } ?? here.first { $0.kind == .remote })?.shortName
        }
        func newStrand(near col: Int, name: String?, live: Bool) -> Int {
            var used = Set<Int>()
            for (k, lane) in lanes.enumerated() where abs(k - col) <= 3 {
                if let lane { used.insert(strands[lane.strand].color) }
            }
            let seed = name.map { Int($0.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 } % UInt32(GraphLayout.colors)) }
                ?? (strands.count * 3) % GraphLayout.colors
            let pick = (0..<GraphLayout.colors).map { (seed + $0) % GraphLayout.colors }.first { !used.contains($0) } ?? seed
            strands.append(Strand(color: pick, live: live))
            return strands.count - 1
        }
        /// A free lane, leaving a row's gap so two lines never look like one.
        func freeLane(at row: Int) -> Int {
            let first = trunkShown ? 1 : 0
            var k = first
            while k < lanes.count {
                if lanes[k] == nil, row - (freedAt[k] ?? -9) > 1 { return k }
                k += 1
            }
            while lanes.count <= k { lanes.append(nil) }
            return k
        }

        rows.reserveCapacity(commits.count)
        for (i, commit) in commits.enumerated() {
            let arriving = lanes.indices.filter { lanes[$0]?.expects == commit.id && lanes[$0]!.visible }
            var isTrunk = trunkSet.contains(commit.id)
            if case .wip(let path) = commit.kind, !trunkWipPlaced, commit.parents.first == repo.trunkTip, trunkShown,
               let branch = repo.defaultBranch, repo.worktrees.first(where: { $0.path == path })?.branch == branch {
                isTrunk = true
                trunkWipPlaced = true
            }

            let col: Int, strand: Int
            if isTrunk {
                col = 0; strand = GraphLayout.trunk
            } else if let k = arriving.first(where: { !lanes[$0]!.dashed }) ?? arriving.first {
                col = k; strand = lanes[k]!.strand
            } else {
                col = freeLane(at: i)
                strand = newStrand(near: col, name: name(of: commit), live: true)
            }

            var row = Row(commit: commit, col: col, strand: strand, refs: refsAt[commit.id] ?? [])
            for (k, lane) in lanes.enumerated() {
                guard let lane, lane.visible else { continue }
                let line = Line(col: k, strand: lane.strand, dashed: lane.dashed)
                if arriving.contains(k) {
                    if k == col { row.top = line } else { row.joins.append(line) }
                } else if k == col {
                    row.top = line          // trunk work in progress drawn over an already visible trunk
                } else {
                    row.through.append(line)
                }
            }
            for k in arriving where k != col { lanes[k] = nil; freedAt[k] = i }

            let dashed = !commit.isCommit
            // A parent beyond the loaded history still gets a line if there's more to load.
            let parents = commit.parents.filter { index[$0] != nil || truncated }
            if let first = parents.first {
                lanes[col] = Lane(expects: first, strand: strand, dashed: dashed, visible: true)
                row.bottom = Line(col: col, strand: strand, dashed: dashed)
            } else {
                lanes[col] = nil
                freedAt[col] = i
            }
            for parent in parents.dropFirst() where parent != parents.first {
                if let k = lanes.indices.first(where: { $0 != col && lanes[$0]?.expects == parent }) {
                    lanes[k]!.visible = true
                    row.splits.append(Line(col: k, strand: lanes[k]!.strand, dashed: false))
                } else {
                    let k = freeLane(at: i)
                    // Merging older trunk into a branch is the branch's own doing, so it keeps that colour.
                    let s: Int
                    if trunkSet.contains(parent) { s = strand }
                    else { s = newStrand(near: k, name: index[parent].flatMap { name(of: commits[$0]) }, live: false) }
                    lanes[k] = Lane(expects: parent, strand: s, dashed: false, visible: true)
                    row.splits.append(Line(col: k, strand: s, dashed: false))
                }
            }
            laneCount = max(laneCount, (lanes.lastIndex { $0 != nil } ?? 0) + 1, col + 1, (row.joins.map(\.col).max() ?? 0) + 1)
            rows.append(row)
        }
    }

    func strand(at commit: String?) -> Strand? {
        commit.flatMap { index[$0] }.map { strands[rows[$0].strand] }
    }

    /// Rows that belong to the branch ending at `tip` and not to the trunk.
    /// For the trunk itself, or a branch it already contains, the first-parent line.
    func rows(ofBranchAt tip: String, trunkTip: String?) -> Set<Int> {
        guard let start = index[tip] else { return [] }
        func reach(_ from: Int) -> Set<Int> {
            var seen: Set<Int> = [from], todo = [from]
            while let i = todo.popLast() {
                for p in rows[i].commit.parents { if let j = index[p], seen.insert(j).inserted { todo.append(j) } }
            }
            return seen
        }
        let trunk = trunkTip.flatMap { index[$0] }
        var result = trunk == start ? [] : reach(start).subtracting(trunk.map(reach) ?? [])
        if result.isEmpty {
            var step: Int? = start
            while let i = step, result.insert(i).inserted { step = rows[i].commit.parents.first.flatMap { index[$0] } }
        }
        // Work in progress on top of the branch is part of it.
        for (i, row) in rows.enumerated() {
            guard !row.commit.isCommit else { continue }
            if row.commit.parents.first == tip { result.insert(i) }
        }
        return result
    }
}
