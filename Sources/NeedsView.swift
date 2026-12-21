import SwiftUI

/// Everything waiting for you across every project, and nothing else.
struct NeedsView: View {
    @ObservedObject var store: Store
    @State private var allStale = false

    var body: some View {
        let needs = store.needs
        VStack(spacing: 0) {
            if needs.isEmpty {
                ContentUnavailableView("Nothing needs you", systemImage: "checkmark.circle", description: Text("Everything is committed, pushed and up to date."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Need.Kind.allCases, id: \.self) { kind in section(kind, needs.filter { $0.kind == kind }) }
                    }
                    .padding(.horizontal, 14).padding(.bottom, 20).frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            StatusLine(store: store, fetches: store.fetches)
        }
        .background(Color.canvas)
        .navigationTitle("Needs You")
        .navigationSubtitle(needs.isEmpty ? "" : "\(plural(needs.count, "thing")) in \(plural(Set(needs.map(\.repo)).count, "project"))")
        .toolbar {
            ToolbarItem {
                Button { store.fetchAll() } label: { Label("Fetch All", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(!store.fetching.isEmpty || !store.repos.contains { !$0.remotes.isEmpty })
                    .help("Fetch every project. Gets coworkers’ new commits; your files and branches stay as they are.")
            }
        }
    }

    @ViewBuilder private func section(_ kind: Need.Kind, _ needs: [Need]) -> some View {
        if !needs.isEmpty {
            // What's gone stale can be a very long list, and it can wait.
            let few = kind == .stale && !allStale && needs.count > 6 ? 5 : needs.count
            HStack(spacing: 8) {
                Image(systemName: kind.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(kind.tint).frame(width: 18).accessibilityHidden(true)
                Text(kind.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                Text("\(needs.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.faint)
            }
            .padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 5)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ForEach(needs.prefix(few)) { NeedRow(store: store, need: $0) }
            if few < needs.count {
                Button("Show \(needs.count - few) more") { allStale = true }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.soft).padding(.leading, 36).padding(.vertical, 6)
            }
        }
    }
}

private struct NeedRow: View {
    @ObservedObject var store: Store
    var need: Need
    var body: some View {
        Button { store.open(need) } label: {
            HStack(spacing: 12) {
                Text(need.project).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).frame(width: 150, alignment: .leading)
                BranchName(name: need.place, size: 12.5, weight: .regular).frame(minWidth: 90, maxWidth: 260, alignment: .leading)
                Text(need.detail).font(.system(size: 12.5)).foregroundStyle(need.kind == .uncommitted || need.kind == .unpulled ? need.kind.tint : .soft)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(need.date?.short ?? "").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Color.faint).frame(width: 34, alignment: .trailing)
            }
            .padding(.leading, 36).padding(.trailing, 12).padding(.vertical, 7)
        }
        .buttonStyle(QuietButton())
        .contextMenu { if let path = need.worktree ?? store.repos.first(where: { $0.id == need.repo })?.path { OpenMenuItems(path: path) } }
        .accessibilityElement(children: .combine)
    }
}

extension Need.Kind {
    var title: String {
        switch self { case .uncommitted: "Uncommitted"; case .unpushed: "Not pushed"; case .unpulled: "To pull"; case .stale: "Going stale" }
    }
    var symbol: String {
        switch self { case .uncommitted: "pencil"; case .unpushed: "arrow.up"; case .unpulled: "arrow.down"; case .stale: "clock" }
    }
    var tint: Color {
        switch self { case .uncommitted: .edited; case .unpushed: Color(nsColor: Theme.palette[5]); case .unpulled: .added; case .stale: .faint }
    }
}
