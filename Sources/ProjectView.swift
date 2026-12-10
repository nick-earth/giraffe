import SwiftUI

struct ProjectView: View {
    @ObservedObject var store: Store
    @ObservedObject var model: ProjectModel
    @ObservedObject var fetches: FetchActivity

    var body: some View {
        VStack(spacing: 0) {
            if let repo = model.repo {
                FetchLine(fetches: fetches, id: repo.id)
                if repo.worktrees.count > 0 { Checkouts(model: model, repo: repo) }
                if let news = store.arrivals[repo.id] {
                    ArrivalBanner(arrival: news, show: { model.reveal(arrived: news.newest); store.markSeen(repo.id) }, dismiss: { store.markSeen(repo.id) })
                }
                if model.focused != nil || model.matches != nil { statusBar }
                Divider().overlay(Color.hairline)
                if repo.failure != nil || (model.layout.rows.isEmpty && !model.loading) {
                    ContentUnavailableView(repo.failure ?? "No commits yet", systemImage: "leaf",
                                           description: Text(repo.failure == nil ? "The graph starts with the first commit." : "Check that the folder opens in Terminal with git status."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // One split view throughout, so opening a diff keeps the graph's place.
                    VSplitView {
                        GraphScroll(model: model, tick: store.tick).frame(minHeight: 140, maxHeight: .infinity)
                        if let file = model.file { DiffPane(model: model, file: file).frame(minHeight: 160, idealHeight: 340, maxHeight: .infinity) }
                    }
                }
            }
        }
        .background(Color.canvas)
        .navigationTitle(model.repo?.name ?? "")
        .navigationSubtitle(subtitle)
        .searchable(text: $model.query, placement: .toolbar, prompt: "Search commits")
        .onSubmit(of: .search) { model.nextMatch() }
        .inspector(isPresented: $model.panelShown) {
            Inspector(model: model).inspectorColumnWidth(min: 270, ideal: 320, max: 480)
        }
        .toolbar {
            ToolbarItemGroup {
                Menu {
                    Toggle("Remote Branches", isOn: $model.showRemotes)
                    Toggle("Tags", isOn: $model.showTags)
                } label: { Label("Show in Graph", systemImage: "eye") }
                    .help("Choose what the graph shows")
                if let repo = model.repo {
                    Menu {
                        Button("Fetch This Project") { Task { await store.fetch(repo.id) } }.disabled(repo.remotes.isEmpty)
                        Button("Fetch All Projects") { store.fetchAll() }
                        Divider()
                        Toggle("Fetch Automatically", isOn: $store.autoFetch)
                        Text("This project every 5 minutes, others every 30")
                    } label: { Label("Fetch", systemImage: "arrow.down.circle") } primaryAction: { Task { await store.fetch(repo.id) } }
                        .disabled(store.fetching.contains(repo.id))
                        .help(repo.remotes.isEmpty ? "This project has no remote to fetch from" : "Get coworkers’ new commits. Your files and branches stay as they are.")
                    Menu { OpenMenuItems(path: repo.mainWorktree?.path ?? repo.path) } label: { Label("Open Project", systemImage: "arrow.up.forward.app") }
                        .help("Open this project in another app")
                }
                Button { model.panelShown.toggle() } label: { Label("Details", systemImage: "sidebar.trailing") }
                    .help("Show or hide branches and commit details")
            }
        }
    }

    /// The remote's branches are only as fresh as the last fetch, so say when that was.
    private var subtitle: String {
        guard let repo = model.repo else { return "" }
        let path = (repo.path as NSString).abbreviatingWithTildeInPath
        guard !repo.remotes.isEmpty else { return path }
        if store.fetching.contains(repo.id) { return path + "  ·  " + (fetches.progress[repo.id]?.text ?? "waiting to fetch…") }
        if let problem = store.fetchProblems[repo.id] { return path + "  ·  " + problem.text }
        return path + "  ·  " + (repo.lastFetch.map { "last fetched \($0.ago)" } ?? "not fetched since it was cloned")
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if let focus = model.focused {
                Image(systemName: "scope").foregroundStyle(Color.soft)
                BranchName(name: focus.title, size: 12.5)
                Text(plural(focus.rows.count, "commit")).foregroundStyle(Color.soft)
            }
            if let matches = model.matches {
                Text(matches.isEmpty ? "No commits match “\(model.query)”" : plural(matches.count, "match", "matches")).foregroundStyle(Color.soft)
                if !matches.isEmpty {
                    Button { model.nextMatch(-1) } label: { Image(systemName: "chevron.up") }.accessibilityLabel("Previous match")
                    Button { model.nextMatch() } label: { Image(systemName: "chevron.down") }.accessibilityLabel("Next match")
                }
            }
            Spacer()
            if model.focused != nil { Button("Show Everything") { model.unfocus() } }
        }
        .font(.system(size: 12)).controlSize(.small)
        .padding(.horizontal, 24).padding(.bottom, 10)
    }
}

/// Every folder this project is checked out in, so it's obvious where work is happening.
struct Checkouts: View {
    @ObservedObject var model: ProjectModel
    var repo: Repo

    private var ordered: [Worktree] {
        repo.worktrees.sorted { a, b in
            if a.isMain != b.isMain { return a.isMain }
            func latest(_ t: Worktree) -> Date {
                [t.lastEdit, t.claudeSeen, repo.locals.first { $0.name == t.branch }?.date].compactMap { $0 }.max() ?? .distantPast
            }
            return latest(a) > latest(b)
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ordered) { tree in card(tree) }
            }
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 10)
        }
    }

    private func card(_ tree: Worktree) -> some View {
        let chosen = model.selected.map { $0.id == tree.wipID || (!tree.isDirty && $0.id == tree.head) } ?? false
        return Button { model.reveal(tree) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    NodeMark(color: model.color(of: tree), dirty: tree.isDirty, checkedOut: true)
                    BranchName(name: tree.label, size: 13, weight: .semibold)
                }
                HStack(spacing: 8) {
                    if tree.missing { Text("Folder is missing").foregroundStyle(Color.removed) }
                    else {
                        if let op = tree.operation { Text(op).foregroundStyle(Color.removed) }
                        if tree.isDirty {
                            Text("\(tree.changes.count) uncommitted").foregroundStyle(Color.edited)
                            if let edit = tree.lastEdit { Text("edited \(edit.ago)").foregroundStyle(Color.soft) }
                        } else { Text("Nothing uncommitted").foregroundStyle(Color.soft) }
                        if let seen = tree.claudeSeen, seen.isLive { ClaudeBadge(seen: seen) }
                    }
                }
                .font(.system(size: 11.5)).lineLimit(1).padding(.leading, 21)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minWidth: 180, maxWidth: 330, alignment: .leading)
        }
        .buttonStyle(QuietButton(selected: chosen, fill: .raised))
        .help((tree.isMain ? "Main folder: " : "Worktree: ") + (tree.path as NSString).abbreviatingWithTildeInPath)
        .contextMenu { OpenMenuItems(path: tree.path) }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Inspector

struct Inspector: View {
    @ObservedObject var model: ProjectModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $model.panel) {
                Text("Branches").tag(ProjectModel.Panel.branches)
                Text("Commit").tag(ProjectModel.Panel.commit)
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 8)
            if let repo = model.repo {
                if model.panel == .branches { BranchList(model: model, repo: repo) }
                else if let commit = model.selected { CommitDetail(model: model, repo: repo, commit: commit) }
                else {
                    ContentUnavailableView("No commit selected", systemImage: "circle.circle", description: Text("Click a commit in the graph to see what changed."))
                        .frame(maxHeight: .infinity)
                }
            } else { Spacer() }
        }
    }
}

struct BranchList: View {
    @ObservedObject var model: ProjectModel
    var repo: Repo

    var body: some View {
        let locals = repo.locals.sorted { $0.date > $1.date }
        // By name, because comparing every branch with every other is slow when there are thousands.
        let out = Set(repo.worktrees.compactMap(\.branch)), ahead = Set(repo.unmerged.map(\.name))
        let checkedOut = locals.filter { out.contains($0.name) }
        let unmerged = locals.filter { ahead.contains($0.name) && !out.contains($0.name) }
        let rest = locals.filter { !ahead.contains($0.name) && !out.contains($0.name) }
        let names = Set(locals.map(\.name)), tracked = Set(locals.compactMap(\.upstream))
        let remote = repo.refs.filter { $0.kind == .remote && !names.contains($0.shortName) && !tracked.contains($0.name) }.sorted { $0.date > $1.date }
        let trunk = repo.defaultBranch ?? "main"
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                section("Checked out", checkedOut)
                section("Not in \(trunk) yet", unmerged)
                section("Already in \(trunk)", rest, expanded: $model.showAllMerged, keep: 6)
                section("Only on the remote", remote, expanded: $model.showRemoteList, keep: 4)
                if locals.isEmpty && remote.isEmpty {
                    Text("Branches appear here after the first commit.").foregroundStyle(Color.soft).font(.callout).padding(10)
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ refs: [Ref], expanded: Binding<Bool> = .constant(true), keep: Int = .max) -> some View {
        if !refs.isEmpty {
            HStack {
                Text(title)
                Spacer()
                Text("\(refs.count)").monospacedDigit()
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.soft)
            .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
            ForEach(expanded.wrappedValue ? refs : Array(refs.prefix(keep))) { BranchRow(model: model, repo: repo, ref: $0) }
            if refs.count > keep {
                Button(expanded.wrappedValue ? "Show fewer" : "Show \(refs.count - keep) more") { expanded.wrappedValue.toggle() }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.soft).padding(.leading, 29).padding(.vertical, 5)
            }
        }
    }
}

struct BranchRow: View {
    @ObservedObject var model: ProjectModel
    var repo: Repo
    var ref: Ref

    var body: some View {
        let tree = repo.worktree(for: ref.name)
        Button { model.focused?.title == ref.name ? model.unfocus() : model.focus(ref) } label: {
            HStack(alignment: .top, spacing: 8) {
                NodeMark(color: model.color(of: ref), dirty: tree?.isDirty == true, checkedOut: tree != nil).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        BranchName(name: ref.name)
                        Spacer(minLength: 2)
                        Text(ref.date.short).font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.faint)
                    }
                    if let line = standing { Text(line).font(.system(size: 11.5)).foregroundStyle(Color.soft).lineLimit(1) }
                    if let tree, tree.isDirty { Text(plural(tree.changes.count, "uncommitted change")).font(.system(size: 11.5)).foregroundStyle(Color.edited) }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .buttonStyle(QuietButton(selected: model.focused?.title == ref.name))
        .help(ref.subject)
        .contextMenu {
            Button("Copy Branch Name") { Opener.copy(ref.name) }
            Button("Go to Latest Commit") { model.select(id: ref.target) }
            if let tree { Divider(); OpenMenuItems(path: tree.path) }
        }
        .accessibilityElement(children: .combine)
    }

    /// Where the branch stands, in words.
    private var standing: String? {
        var parts: [String] = []
        let trunk = repo.defaultBranch ?? "main"
        if ref.kind == .local, ref.name != trunk, let d = repo.divergence[ref.name] {
            switch (d.ahead, d.behind) {
            case (0, 0): parts.append("Same as \(trunk)")
            case (0, _): parts.append("Nothing new, \(d.behind) behind")
            case (_, 0): parts.append("\(d.ahead) ahead of \(trunk)")
            default: parts.append("\(d.ahead) ahead, \(d.behind) behind")
            }
        }
        if ref.kind == .local {
            if ref.upstreamGone { parts.append("deleted on remote") }
            else if ref.upstream != nil {
                if ref.toPush > 0 { parts.append("\(ref.toPush) to push") }
                if ref.toPull > 0 { parts.append("\(ref.toPull) to pull") }
            } else if repo.refs.contains(where: { $0.kind == .remote }), (repo.divergence[ref.name]?.ahead ?? 0) > 0 { parts.append("not pushed") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

struct CommitDetail: View {
    @ObservedObject var model: ProjectModel
    var repo: Repo
    var commit: Commit

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                Divider().overlay(Color.hairline)
                fileList
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var header: some View {
        switch commit.kind {
        case .wip(let path):
            if let tree = repo.worktrees.first(where: { $0.path == path }) {
                title("Uncommitted changes")
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) { NodeMark(color: model.color(of: tree), dirty: true); BranchName(name: tree.label) }
                    if let op = tree.operation { Text("\(op) in progress").foregroundStyle(Color.removed) }
                    if let edit = tree.lastEdit { Text("Last edited \(edit.ago)") }
                    if let seen = tree.claudeSeen { ClaudeBadge(seen: seen) }
                    Text((path as NSString).abbreviatingWithTildeInPath).textSelection(.enabled).foregroundStyle(Color.faint)
                }
                .font(.system(size: 12)).foregroundStyle(Color.soft)
            }
        case .stash(let name):
            title(commit.subject)
            Text("Stashed \(commit.date.ago) as \(name)").font(.system(size: 12)).foregroundStyle(Color.soft)
        case .commit:
            title(commit.subject)
            let body = model.message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            if !body.isEmpty {
                Text(body).font(.system(size: 12.5)).foregroundStyle(Color.soft).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(commit.author).foregroundStyle(Color.ink)
                    if commit.byClaude { Label("with Claude", systemImage: "sparkle").labelStyle(TightLabel()).foregroundStyle(Color.claude) }
                }
                Text(commit.date.formatted(date: .abbreviated, time: .shortened) + " (\(commit.date.ago))")
                if let signature = model.signature { SignatureLine(signature: signature) }
                VStack(alignment: .leading, spacing: 5) {
                    hash(commit.id) { Opener.copy(commit.id) }.help("Copy the full hash")
                    ForEach(Array(commit.parents.enumerated()), id: \.offset) { n, parent in
                        HStack(spacing: 5) {
                            Text(n == 0 ? "follows" : "merges").foregroundStyle(Color.faint)
                            hash(parent) { model.select(id: parent) }.help("Go to this parent commit")
                        }
                    }
                }
            }
            .font(.system(size: 12)).foregroundStyle(Color.soft)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func hash(_ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(id.prefix(7)).font(.system(size: 11.5, design: .monospaced)).fixedSize().foregroundStyle(Color.ink)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.ink.opacity(0.07)))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var fileList: some View {
        if let files = model.files {
            HStack(spacing: 8) {
                Text(files.isEmpty ? "No files changed" : plural(files.count, "file")).fontWeight(.medium).foregroundStyle(Color.ink)
                Spacer()
                let plus = files.compactMap(\.additions).reduce(0, +), minus = files.compactMap(\.deletions).reduce(0, +)
                if plus > 0 { Text("+\(plus)").foregroundStyle(Color.added) }
                if minus > 0 { Text("−\(minus)").foregroundStyle(Color.removed) }
            }
            .font(.system(size: 12).monospacedDigit())
            if case .wip(let root) = commit.kind {
                ChangeTree(model: model, files: Array(files.prefix(1500)), root: root)
                    .padding(.horizontal, -8)
            } else {
            LazyVStack(spacing: 1) {
                ForEach(files.prefix(1500)) { file in
                    Button { model.file?.path == file.path ? model.closeFile() : model.open(file) } label: { FileRow(file: file) }
                        .buttonStyle(QuietButton(selected: model.file?.path == file.path))
                        .contextMenu { Button("Copy Path") { Opener.copy(file.path) } }
                }
            }
            .padding(.horizontal, -8)
            }
            if files.count > 1500 { Text("\(files.count - 1500) more files aren’t listed.").font(.callout).foregroundStyle(Color.soft) }
        } else { ProgressView().controlSize(.small) }
    }
}

/// Whether a commit was signed with a key, and whether that key checks out here.
struct SignatureLine: View {
    var signature: Signature
    var body: some View {
        if signature.kind == .none {
            Label("Not signed", systemImage: "seal").labelStyle(TightLabel()).foregroundStyle(Color.faint)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Label(words, systemImage: icon).labelStyle(TightLabel()).foregroundStyle(tint).fixedSize(horizontal: false, vertical: true)
                if !signature.key.isEmpty {
                    Text(signature.key).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.faint)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help("\(signature.kind.rawValue) key \(signature.key)")
                }
            }
            .help(signature.verdict == .unchecked || signature.verdict == .untrusted
                  ? "Checked against the keys on this Mac. GitHub keeps its own list, so it may show this commit as verified." : "Checked against the keys on this Mac.")
        }
    }
    private var kind: String { signature.kind.rawValue }
    private var words: String {
        switch signature.verdict {
        case .good: signature.signer.isEmpty ? "Verified, signed with \(kind)" : "Verified, signed by \(signature.signer)"
        case .untrusted: "Signed with \(kind), by a key this Mac doesn’t know"
        case .unchecked: "Signed with \(kind), can’t be checked on this Mac"
        case .expired: "Signed with \(kind), but it has expired"
        case .revoked: "Signed with \(kind), but the key was revoked"
        case .bad: "Bad signature, it doesn’t match this commit"
        }
    }
    private var icon: String {
        switch signature.verdict { case .good: "checkmark.seal.fill"; case .bad, .revoked: "xmark.seal.fill"; case .expired: "exclamationmark.triangle"; default: "seal.fill" }
    }
    private var tint: Color {
        switch signature.verdict { case .good: .added; case .bad, .revoked: .removed; case .expired: .edited; default: .soft }
    }
}

struct FileRow: View {
    var file: FileChange
    var body: some View {
        let isFolder = file.path.hasSuffix("/")
        let trimmed = isFolder ? String(file.path.dropLast()) : file.path
        let name = (trimmed as NSString).lastPathComponent, folder = (trimmed as NSString).deletingLastPathComponent
        HStack(spacing: 8) {
            Text(letter).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(tint).frame(width: 12).help(word)
            VStack(alignment: .leading, spacing: 1) {
                Text(name + (isFolder ? "/" : "")).font(.system(size: 12.5)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                if !folder.isEmpty { Text(folder).font(.system(size: 11)).foregroundStyle(Color.faint).lineLimit(1).truncationMode(.head) }
            }
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                if let n = file.additions, n > 0 { Text("+\(n)").foregroundStyle(Color.added) }
                if let n = file.deletions, n > 0 { Text("−\(n)").foregroundStyle(Color.removed) }
            }
            .font(.system(size: 11).monospacedDigit())
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(word): \(file.path)")
    }
    private var letter: String { file.letter }
    private var word: String { file.word }
    private var tint: Color { file.tint }
}

extension FileChange {
    /// The one-letter mark a file's row starts with.
    var letter: String { status == "?" ? "N" : status == "U" ? "!" : String(status) }
    var word: String {
        ["M": "Modified", "A": "Added", "D": "Deleted", "R": "Renamed", "C": "Copied", "T": "Type changed", "U": "Conflict", "?": "New, not added to git"][status] ?? "Changed"
    }
    var tint: Color {
        switch status { case "A", "?": .added; case "D", "U": .removed; case "M": .edited; case "R": .renamed; case "C": .copied; case "T": .retyped; default: .soft }
    }
}
