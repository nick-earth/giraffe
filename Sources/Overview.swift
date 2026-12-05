import SwiftUI

struct Overview: View {
    @ObservedObject var store: Store

    var body: some View {
        let work = store.latestWork
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(summary)
                    .font(.system(size: 13)).foregroundStyle(Color.soft)
                    .padding(.horizontal, 14).padding(.bottom, 22)

                if !work.isEmpty {
                    heading("Latest work")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 420), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                        ForEach(work) { WorkCard(store: store, work: $0) }
                    }
                    .padding(.horizontal, 14).padding(.bottom, 30)
                }
                ForEach(Store.sections(store.repos), id: \.title) { section in
                    heading(section.title)
                    ForEach(section.repos) { RepoRow(store: store, repo: $0) }
                    Color.clear.frame(height: 22)
                }
            }
            .padding(.horizontal, 14).padding(.top, 8)
        }
        .background(Color.canvas)
        .navigationTitle("All Projects")
        .navigationSubtitle("")
    }

    private var summary: String {
        let dirty = store.repos.filter { $0.dirtyCount > 0 }.count
        let branches = store.repos.reduce(0) { $0 + $1.unmerged.count }
        return [plural(store.repos.count, "project"),
                dirty > 0 ? "\(dirty) with uncommitted changes" : nil,
                branches > 0 ? plural(branches, "unmerged branch", "unmerged branches") : nil].compactMap { $0 }.joined(separator: ",  ")
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink)
            .padding(.horizontal, 14).padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

struct WorkCard: View {
    @ObservedObject var store: Store
    var work: Store.Work

    var body: some View {
        let tree = work.worktree
        let name = work.branch?.name ?? tree?.label ?? ""
        let strand = tree.flatMap { work.repo.mini.strand(at: $0.wipID) ?? work.repo.mini.strand(at: $0.head) }
            ?? work.repo.mini.strand(at: work.branch?.target)
        let ahead = work.branch.flatMap { work.repo.divergence[$0.name]?.ahead } ?? 0
        Button { store.open(work) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(work.repo.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.soft).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(work.date.short).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Color.faint)
                }
                HStack(spacing: 7) {
                    NodeMark(color: Theme.color(strand), dirty: tree?.isDirty == true, checkedOut: tree != nil)
                    BranchName(name: name, size: 14, weight: .semibold)
                }
                HStack(spacing: 10) {
                    if let op = tree?.operation { Text(op).foregroundStyle(Color.removed) }
                    if let n = tree?.changes.count, n > 0 { Text("\(n) uncommitted").foregroundStyle(Color.edited) }
                    if ahead > 0, name != work.repo.defaultBranch { Text("\(ahead) ahead").foregroundStyle(Color.soft) }
                    Spacer(minLength: 0)
                    if let seen = tree?.claudeSeen, seen.isLive { ClaudeBadge(seen: seen) }
                }
                .font(.system(size: 11.5)).lineLimit(1)
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(QuietButton(fill: .raised))
        .contextMenu { OpenMenuItems(path: tree?.path ?? work.repo.path) }
        .accessibilityElement(children: .combine)
    }
}

struct RepoRow: View {
    @ObservedObject var store: Store
    var repo: Repo

    var body: some View {
        Button { store.selection = repo.id } label: {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let news = store.arrivals[repo.id] { NewDot(arrival: news) }
                        Text(repo.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                        if !repo.group.isEmpty { Text(repo.group).font(.system(size: 11.5)).foregroundStyle(Color.faint).lineLimit(1) }
                    }
                    BranchName(name: repo.currentLabel, size: 12, weight: .regular)
                }
                .frame(width: 210, alignment: .leading)

                if let failure = repo.failure {
                    Text(failure).font(.system(size: 12)).foregroundStyle(Color.removed).frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    MiniGraph(layout: repo.mini).frame(height: MiniGraph.height(repo.mini)).frame(maxWidth: .infinity)
                }

                HStack(spacing: 10) {
                    if let seen = repo.claudeSeen, seen.isLive { ClaudeBadge(seen: seen, compact: true) }
                    if repo.unmerged.count > 0 {
                        Label("\(repo.unmerged.count)", systemImage: "arrow.triangle.branch").labelStyle(TightLabel())
                            .foregroundStyle(Color.soft).help(plural(repo.unmerged.count, "unmerged branch", "unmerged branches"))
                            .accessibilityLabel(plural(repo.unmerged.count, "unmerged branch", "unmerged branches"))
                    }
                    if repo.toPull > 0 { PullCount(count: repo.toPull) }
                    if repo.dirtyCount > 0 { EditedCount(count: repo.dirtyCount) }
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .frame(width: 124, alignment: .trailing)

                Text(repo.lastActivity?.short ?? "").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Color.faint)
                    .frame(width: 34, alignment: .trailing)
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(minHeight: 50)
        }
        .buttonStyle(QuietButton())
        .contextMenu { OpenMenuItems(path: repo.mainWorktree?.path ?? repo.path) }
        .accessibilityElement(children: .combine)
    }
}
