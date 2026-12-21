import SwiftUI

struct Sidebar: View {
    @ObservedObject var store: Store
    @ObservedObject private var groups: GroupStore
    @State private var target: String?

    init(store: Store) { self.store = store; groups = store.groups }

    var body: some View {
        VStack(spacing: 0) {
            list
                .sheet(item: $groups.editing) { GroupEditor(groups: groups, draft: $0) }
            Divider()
            FetchBar(fetches: store.fetches)
            HStack(spacing: 0) {
                folders
                SettingsLink { Image(systemName: "gearshape").padding(8).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Settings").accessibilityLabel("Settings").padding(.trailing, 10)
            }
        }
    }

    private var list: some View {
        List(selection: $store.selection) {
            Label("Needs You", systemImage: "tray")
                .badge(store.needs.filter { $0.kind != .stale }.count)
                .tag(Store.overview)   // last: a badge around it hides it from the list, and the row can't be clicked
            let shown = store.filtered
            if groups.shown {
                GroupSections(groups: groups, repos: shown, filtering: !store.filter.trimmingCharacters(in: .whitespaces).isEmpty, target: $target, addFolders: store.add) { row($0) }
            } else {
                ForEach(shown) { row($0) }
            }
            if shown.isEmpty, !store.filter.isEmpty {
                Text("No project or branch matches “\(store.filter)”.").foregroundStyle(.secondary).font(.callout)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
                TextField("Filter projects", text: $store.filter).textFieldStyle(.plain)
                    .onExitCommand { store.filter = "" }
                if !store.filter.isEmpty {
                    Button { store.filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear filter")
                }
                GroupsToggle(groups: groups)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    private func row(_ repo: Repo) -> some View {
        SidebarRow(repo: repo, fetches: store.fetches, arrival: store.selection == repo.id ? nil : store.arrivals[repo.id])
            .contextMenu {
                GroupMenu(groups: groups, project: repo.id)
                Divider()
                OpenMenuItems(path: repo.mainWorktree?.path ?? repo.path)
            }
            .draggable(DraggedProject(id: repo.id)) { Text(repo.name).fontWeight(.medium).padding(6) }
            .tag(repo.id)
    }

    private var folders: some View {
            Menu {
                ForEach(store.roots, id: \.self) { root in
                    Menu((root as NSString).abbreviatingWithTildeInPath) {
                        Button("Show in Finder") { Opener.reveal(root) }
                        Button("Remove from Giraffe") { store.remove(root: root) }
                    }
                }
                Divider()
                Button("Add Folder…") { store.chooseFolder() }
                Button("Look for New Projects") { Task { await store.scan() } }
            } label: {
                HStack(spacing: 7) {
                    if store.scanning { ProgressView().controlSize(.small) } else { Image(systemName: "folder").accessibilityHidden(true) }
                    Text(store.scanning ? "Looking for projects…" : store.roots.count == 1 ? (store.roots[0] as NSString).abbreviatingWithTildeInPath : plural(store.roots.count, "folder"))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .foregroundStyle(.secondary).font(.callout)
            .padding(.leading, 18).padding(.vertical, 11)
    }
}

/// How a round of fetching is going. One project shows its own progress, so this is for two or more.
struct FetchBar: View {
    @ObservedObject var fetches: FetchActivity
    var body: some View {
        if fetches.total > 1 {
            VStack(alignment: .leading, spacing: 5) {
                Text("Fetching \(min(fetches.done + 1, fetches.total)) of \(fetches.total)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                ProgressView(value: fetches.fraction).progressViewStyle(.linear).controlSize(.small)
            }
            .padding(.horizontal, 18).padding(.top, 10)
            .accessibilityElement(children: .combine)
        }
    }
}

struct SidebarRow: View {
    var repo: Repo
    @ObservedObject var fetches: FetchActivity
    var arrival: Arrival?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if let arrival { NewDot(arrival: arrival) }
                Text(repo.name).fontWeight(.medium).lineLimit(1)
                if let seen = repo.claudeSeen, seen.isLive { ClaudeBadge(seen: seen, compact: true) }
                Spacer(minLength: 4)
                if let now = fetches.progress[repo.id] {
                    FetchRing(progress: now)
                } else {
                    Text(repo.lastActivity?.short ?? "").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 8) {
                Text(repo.currentLabel).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if repo.worktrees.count > 1 {
                    Label("\(repo.worktrees.count)", systemImage: "folder").labelStyle(TightLabel()).foregroundStyle(.secondary)
                        .help("\(repo.worktrees.count) working folders")
                }
                if repo.toPull > 0 { PullCount(count: repo.toPull) }
                if repo.dirtyCount > 0 { EditedCount(count: repo.dirtyCount) }
            }
            .font(.caption)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}
