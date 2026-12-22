import AppKit
import SwiftUI

/// Fetches under way. Kept apart from Store because the numbers move many times a second,
/// and only the few views showing them should redraw.
@MainActor
final class FetchActivity: ObservableObject {
    /// Only fetches that have really started. The others are waiting their turn.
    @Published private(set) var progress: [String: Fetcher.Progress] = [:]
    /// Counts since fetching was last idle, for "12 of 50".
    @Published private(set) var total = 0
    @Published private(set) var done = 0
    private(set) var active = Set<String>()

    func add(_ id: String) { if active.isEmpty { total = 0; done = 0 }; active.insert(id); total += 1 }
    func update(_ id: String, _ value: Fetcher.Progress) { if active.contains(id) { progress[id] = value } }
    func finish(_ id: String) {
        active.remove(id); progress[id] = nil; done += 1
        if active.isEmpty { total = 0; done = 0 }
    }
    /// Counts part-finished projects too, so the bar keeps moving through a big one.
    var fraction: Double { total == 0 ? 0 : min(1, (Double(done) + progress.values.reduce(0) { $0 + ($1.fraction ?? 0) }) / Double(total)) }
}

/// Everything Giraffe knows: the chosen folders, the projects in them, and what's on screen.
@MainActor
final class Store: ObservableObject {
    static let overview = "overview"

    @Published private(set) var roots: [String]
    @Published private(set) var repos: [Repo] = []
    @Published private(set) var scanning = false
    @Published var selection: String? = Store.overview { didSet { if selection != oldValue { if let oldValue { markSeen(oldValue) }; openSelection() } } }
    @Published var filter = ""
    @Published var quickOpen = false { didSet { quickQuery = ""; quickIndex = 0 } }
    @Published var quickQuery = "" { didSet { quickIndex = 0 } }
    @Published var quickIndex = 0
    /// Moves every half minute so "5m ago" stays true.
    @Published private(set) var tick = Date()

    @Published private(set) var fetching = Set<String>()
    @Published private(set) var fetchProblems: [String: Fetcher.Problem] = [:]
    /// Off unless someone turns it on.
    @Published var autoFetch = UserDefaults.standard.bool(forKey: "autoFetch") {
        didSet { UserDefaults.standard.set(autoFetch, forKey: "autoFetch"); fetchDue() }
    }
    let fetches = FetchActivity()
    /// New commits from the remote, until the project is looked at.
    @Published private(set) var arrivals: [String: Arrival] = [:]
    /// Where each remote branch was when the project was last looked at, kept only while something is new.
    private var lastSeen: [String: Set<String>] = [:]
    private var fetchTried: [String: Date] = [:]
    /// Heartbeats the open project's new commits have been on screen for.
    private var watchedFor = 0

    let project = ProjectModel()
    let groups = GroupStore()
    let gitMissing = Git.executable == nil

    private var found: [String: Scanner.Found] = [:]
    private var known: [String: Repo] = [:]
    private var busy = Set<String>()
    private var again = Set<String>()
    private var publishPending = false
    private var rescanPending = false
    private var watcher: Watcher?
    private var watched: [String] = []
    private var timers: [Timer] = []

    init() {
        roots = UserDefaults.standard.stringArray(forKey: "roots") ?? []
        timers.append(Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.heartbeat() }
        })
        if !roots.isEmpty { Task { await scan() } }
    }

    // MARK: Folders

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Folder"
        panel.message = "Choose a folder that holds your projects. Giraffe finds every git project inside it."
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        var isDir: ObjCBool = false
        let paths = urls.filter(\.isFileURL).map { Scanner.canonical($0.path) }
            .filter { FileManager.default.fileExists(atPath: $0, isDirectory: &isDir) && isDir.boolValue && !roots.contains($0) }
        guard !paths.isEmpty else { return }
        setRoots(roots + paths)
    }

    func remove(root: String) { setRoots(roots.filter { $0 != root }) }

    private func setRoots(_ new: [String]) {
        roots = new
        UserDefaults.standard.set(new, forKey: "roots")
        Task { await scan() }
    }

    // MARK: Scanning

    func scan() async {
        scanning = true
        let roots = roots
        let hits = await Git.background { roots.flatMap { Scanner.repositories(under: $0) } }
        guard roots == self.roots else { return }
        found = Dictionary(hits.map { ($0.gitDir, $0) }, uniquingKeysWith: { a, _ in a })
        known = known.filter { found[$0.key] != nil }
        await withTaskGroup(of: Void.self) { group in
            for id in found.keys { group.addTask { await self.refresh(id) } }
        }
        guard roots == self.roots else { return }
        scanning = false
        publish()
    }

    func refresh(_ id: String) async {
        guard let place = found[id] else { return }
        if !busy.insert(id).inserted { again.insert(id); return }
        let started = Date()
        let previous = known[id]
        func read() async -> Repo? {
            await Git.background { FileManager.default.fileExists(atPath: id + "/HEAD") ? RepoReader.summary(place, previous: previous) : nil }
        }
        var repo = await read()
        // A clean checkout that suddenly has changes may only be catching a save half-way through,
        // so look again a moment later before moving anything around.
        if let first = repo, let previous, first.newlyDirty(since: previous) {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            repo = await read()
        }
        if found[id] != nil {
            // What's new comes first, so the graph knows which rows to reveal when it gets them.
            if let old = known[id], let repo { await noticeArrivals(old, repo) }
            if found[id] != nil, known[id] != repo { known[id] = repo; publishSoon() }
            if repo == nil { found[id] = nil }
        }
        // A busy build folder shouldn't keep a slow project refreshing back to back.
        if again.contains(id) {
            let rest = max(1, -started.timeIntervalSinceNow * 4)
            try? await Task.sleep(nanoseconds: UInt64(rest * 1e9))
        }
        busy.remove(id)
        if again.remove(id) != nil { Task { await refresh(id) } }
    }

    private func noticeArrivals(_ old: Repo, _ new: Repo) async {
        func tips(_ repo: Repo) -> Set<String> { Set(repo.refs.filter { $0.kind == .remote }.map(\.target)) }
        guard old.refs != new.refs, tips(old) != tips(new) || arrivals[new.id] != nil else { return }
        let before = lastSeen[new.id] ?? tips(old)
        lastSeen[new.id] = before
        let news = await Git.background { RepoReader.arrival(in: new, since: before) }
        // Looked at while we were counting.
        guard lastSeen[new.id] != nil else { return }
        if news == nil { lastSeen[new.id] = nil }
        if arrivals[new.id] != news { withAnimation(.snappy) { arrivals[new.id] = news } }
    }

    func markSeen(_ id: String) {
        lastSeen[id] = nil
        watchedFor = 0
        if arrivals[id] != nil { withAnimation(.snappy) { arrivals[id] = nil } }
    }

    private func publishSoon() {
        guard !publishPending else { return }
        publishPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in publishPending = false; publish() }
    }

    private func publish() {
        let sorted = known.values.sorted {
            let a = $0.lastActivity ?? .distantPast, b = $1.lastActivity ?? .distantPast
            return a == b ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : a > b
        }
        if sorted != repos { repos = sorted }
        if let id = selection, id != Store.overview {
            if let repo = known[id] { project.show(repo) } else if !scanning { selection = Store.overview }
        }
        watch()
    }

    private func openSelection() {
        if let id = selection, let repo = known[id] { project.show(repo) } else { project.close() }
    }

    // MARK: Staying current

    private func watch() {
        // Every repository and live worktree that isn't already inside a watched folder. Written out step by step:
        // older Swift compilers time out type-checking it as one chain.
        var outside = Set<String>()
        for repo in known.values {
            let live: [String] = repo.worktrees.filter { !$0.missing }.map(\.path)
            for path in [repo.id] + live where !roots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                outside.insert(path)
            }
        }
        let paths: [String] = roots + outside.sorted()
        guard paths != watched else { return }
        watched = paths
        watcher = paths.isEmpty ? nil : Watcher(paths: paths) { [weak self] changed in self?.filesChanged(changed) }
    }

    private func filesChanged(_ paths: Set<String>) {
        var owners: [(prefix: String, id: String)] = []
        for repo in known.values {
            owners.append((repo.id + "/", repo.id))
            owners += repo.worktrees.map { ($0.path + "/", repo.id) }
        }
        var touched = Set<String>(), stranger = false
        for path in paths {
            if let owner = owners.filter({ path.hasPrefix($0.prefix) }).max(by: { $0.prefix.count < $1.prefix.count }) {
                // A fetch writes to .git as it goes and refreshes once it's done. Reading half-way through would show
                // new commits before it's known that they're new.
                if fetching.contains(owner.id), path.hasPrefix(owner.id + "/") { continue }
                touched.insert(owner.id)
            } else if path.contains("/.git/") || path.hasSuffix(".git/HEAD/") {
                stranger = true
            }
        }
        for id in touched { Task { await refresh(id) } }
        if stranger, !rescanPending {
            rescanPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
                rescanPending = false
                Task { await scan() }
            }
        }
    }

    private func heartbeat() async {
        tick = Date()
        fetchDue()
        // New commits stop glowing once the project has been open in front of someone for about a minute.
        if let id = selection, arrivals[id] != nil, NSApp.isActive {
            watchedFor += 1
            if watchedFor > 3 { markSeen(id) }
        }
        let trees = known.values.flatMap { repo in repo.worktrees.map { (repo.id, $0.path) } }
        let seen = await Git.background { trees.map { ($0.0, $0.1, ClaudeActivity.lastSeen(in: $0.1)) } }
        var changed = false
        for (id, path, date) in seen {
            guard let date, let i = known[id]?.worktrees.firstIndex(where: { $0.path == path }),
                  known[id]!.worktrees[i].claudeSeen != date else { continue }
            known[id]!.worktrees[i].claudeSeen = date
            known[id]!.lastActivity = max(known[id]!.lastActivity ?? date, date)
            changed = true
        }
        if changed { publish() }
    }

    // MARK: Fetching

    func fetch(_ id: String) async {
        guard let repo = known[id], !repo.remotes.isEmpty, fetching.insert(id).inserted else { return }
        fetchTried[id] = Date()
        fetches.add(id)
        let problem = await Fetcher.fetch(id, remotes: repo.remotes) { [fetches] value in
            Task { @MainActor in fetches.update(id, value) }
        }
        fetches.finish(id)
        fetching.remove(id)
        fetchProblems[id] = problem
        await refresh(id)
    }

    func fetchAll() { for id in known.keys { Task { await fetch(id) } } }

    /// When a project is next due to be fetched by itself. Nil if that's off or there's nowhere to fetch from.
    func nextFetch(_ repo: Repo) -> Date? {
        guard autoFetch, !repo.remotes.isEmpty else { return nil }
        let last = max(repo.lastFetch ?? .distantPast, fetchTried[repo.id] ?? .distantPast)
        // Something that needs a person won't fix itself, so ask far less often.
        let stuck = fetchProblems[repo.id].map { $0 != .unreachable } ?? false
        return last.addingTimeInterval((repo.id == selection ? 5 : 30) * 60 * (stuck ? 12 : 1))
    }

    /// The open project every 5 minutes, the rest every half hour and only a couple at a time.
    private func fetchDue() {
        func due(_ repo: Repo) -> Bool { !fetching.contains(repo.id) && nextFetch(repo).map { $0 <= Date() } ?? false }
        var next = repos.filter { $0.id != selection && due($0) }.prefix(2).map(\.id)
        if let id = selection, let open = known[id], due(open) { next.append(id) }
        for id in next { Task { await fetch(id) } }
    }

    // MARK: What the lists show

    var filtered: [Repo] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return repos }
        return repos.filter { repo in
            repo.name.localizedCaseInsensitiveContains(q) || repo.group.localizedCaseInsensitiveContains(q)
                || repo.locals.contains { $0.name.localizedCaseInsensitiveContains(q) }
        }
    }

    var needs: [Need] { Need.all(in: repos) }

    /// Goes to it: uncommitted changes open, and a branch lights up on its own.
    func open(_ need: Need) {
        guard let repo = known[need.repo] else { return }
        selection = repo.id
        if let tree = repo.worktrees.first(where: { $0.path == need.worktree }) { project.reveal(tree) }
        else if let ref = repo.locals.first(where: { $0.name == need.place }) {
            // What's waiting to be pulled is only on the remote's copy of the branch.
            let remote = need.kind == .unpulled ? repo.refs.first { $0.kind == .remote && $0.name == ref.upstream } : nil
            project.focus(remote ?? ref)
        }
    }

    // MARK: Quick open

    struct Jump: Identifiable {
        var id: String
        var title: String
        var detail: String
        var symbol: String
        var repo: Repo
        var ref: Ref?
        var tree: Worktree?
        var date: Date
    }

    var jumps: [Jump] {
        let words = quickQuery.lowercased().split(separator: " ")
        var hits: [(score: Int, jump: Jump)] = []
        func offer(_ jump: Jump, _ title: String, _ context: String) {
            let name = title.lowercased(), all = name + " " + context.lowercased()
            guard words.allSatisfy({ all.contains($0) }) else { return }
            let first = words.first ?? ""
            let score = first.isEmpty ? 0 : name == first ? 3 : name.split(whereSeparator: { "/-_. ".contains($0) }).contains { $0.hasPrefix(first) } ? 2 : name.contains(first) ? 1 : 0
            hits.append((score, jump))
        }
        for repo in repos {
            offer(Jump(id: repo.id, title: repo.name, detail: repo.group.isEmpty ? repo.currentLabel : repo.group + "  ·  " + repo.currentLabel,
                       symbol: "folder", repo: repo, date: repo.lastActivity ?? .distantPast), repo.name, repo.group)
            guard !words.isEmpty else { continue }
            for ref in repo.locals {
                let tree = repo.worktree(for: ref.name)
                offer(Jump(id: repo.id + ref.id, title: ref.name, detail: repo.name, symbol: "arrow.triangle.branch",
                           repo: repo, ref: ref, tree: tree, date: ref.date), ref.name, repo.name + " " + (tree?.folder ?? ""))
            }
        }
        return hits.sorted { $0.score == $1.score ? $0.jump.date > $1.jump.date : $0.score > $1.score }.prefix(40).map(\.jump)
    }

    func take(_ jump: Jump) {
        quickOpen = false
        selection = jump.repo.id
        if let ref = jump.ref { project.focus(ref) }
    }
}

/// The project on screen: its graph, and what's selected in it.
@MainActor
final class ProjectModel: ObservableObject {
    enum Panel { case branches, commit }
    struct Focus: Equatable { var title: String; var tip: String; var rows: Set<Int> }
    struct Scroll: Equatable { var row: Int; var stamp: Int }

    @Published private(set) var repo: Repo?
    @Published private(set) var layout = GraphLayout()
    @Published private(set) var loading = false
    @Published private(set) var selected: Commit?
    @Published private(set) var message = ""
    /// Nil until it has been looked up.
    @Published private(set) var signature: Signature?
    /// Where GitHub has the project, if it does. Read with the signature, so its lines never change their minds about asking.
    private(set) var gitHub: GitHubCheck.Repository?
    /// The one before it, which is most likely what the next commit's looks like.
    private(set) var lastSignature: Signature?
    @Published private(set) var files: [FileChange]?
    @Published private(set) var file: FileChange?
    @Published private(set) var diff: Diff?
    @Published private(set) var focused: Focus?
    @Published private(set) var scroll: Scroll?
    @Published private(set) var matches: [Int]?
    @Published var query = "" { didSet { if query != oldValue { search() } } }
    @Published var panel = Panel.branches
    @Published var panelShown = true
    @Published var showAllMerged = false
    @Published var showRemoteList = false
    @Published var showRemotes = UserDefaults.standard.object(forKey: "remotes") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showRemotes, forKey: "remotes"); refilter() }
    }
    @Published var showTags = UserDefaults.standard.object(forKey: "tags") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTags, forKey: "tags"); refilter() }
    }

    private struct Shown: Hashable { var remotes: Bool, tags: Bool }
    /// The open project's graph for each choice of what to show, so changing it takes no time. Emptied when the project changes.
    private var ready: [Shown: GraphLayout] = [:]
    private var limit = 2000 { didSet { ready = [:] } }
    private var loadStamp = 0
    private var detailStamp = 0
    private var scrollStamp = 0
    /// Something asked for before the graph had loaded.
    private var waiting: (() -> Void)?

    func close() {
        repo = nil
        reset()
    }

    private func reset() {
        layout = GraphLayout()
        limit = 2000
        loadStamp += 1
        waiting = nil
        focused = nil
        scroll = nil
        query = ""
        panel = .branches
        showAllMerged = false
        showRemoteList = false
        clearSelection()
    }

    func show(_ new: Repo) {
        guard new != repo else { return }
        if new.id != repo?.id { reset() }
        repo = new
        ready = [:]
        Task { await load() }
    }

    /// Remote branches or tags were switched on or off.
    private func refilter() {
        guard let graph = ready[Shown(remotes: showRemotes, tags: showTags)] else { Task { await load() }; return }
        loadStamp += 1   // anything still being read is for the old choice
        loading = false
        take(graph)
    }

    /// Reads the graph for the choices that aren't showing, when someone is about to choose.
    func prepareChoices() {
        guard let repo else { return }
        let limit = limit
        for choice in [true, false].flatMap({ r in [true, false].map { Shown(remotes: r, tags: $0) } }) where ready[choice] == nil {
            Task {
                let graph = await Git.background { RepoReader.graph(repo, limit: limit, remotes: choice.remotes, tags: choice.tags) }
                if self.repo == repo, self.limit == limit { ready[choice] = graph }
            }
        }
    }

    private func load() async {
        guard let repo else { return }
        loadStamp += 1
        let stamp = loadStamp, limit = limit, remotes = showRemotes, tags = showTags
        loading = true
        let graph = await Git.background { RepoReader.graph(repo, limit: limit, remotes: remotes, tags: tags) }
        guard stamp == loadStamp else { return }
        loading = false
        ready[Shown(remotes: remotes, tags: tags)] = graph
        take(graph)
    }

    private func take(_ graph: GraphLayout) {
        if graph != layout {
            layout = graph
            if let f = focused {
                let rows = graph.rows(ofBranchAt: f.tip, trunkTip: repo?.trunkTip)
                focused = rows.isEmpty ? nil : Focus(title: f.title, tip: f.tip, rows: rows)
            }
            search(jump: false)
        }
        // Uncommitted changes move under us, so reload what's showing; commits never change.
        if let old = selected {
            if let i = graph.index[old.id] {
                if !old.isCommit { select(graph.rows[i].commit, openPanel: false, keepFile: true) }
            } else { clearSelection() }
        }
        waiting?()
        waiting = nil
    }

    func loadMore() {
        guard layout.truncated, !loading else { return }
        limit *= 3
        Task { await load() }
    }

    // MARK: Selecting

    func clearSelection() {
        detailStamp += 1
        selected = nil
        files = nil
        message = ""
        signature = nil
        closeFile()
        if panel == .commit { panel = .branches }
    }

    func select(_ commit: Commit, openPanel: Bool = true, keepFile: Bool = false) {
        guard let repo else { return }
        let same = selected?.id == commit.id
        selected = commit
        if openPanel { panel = .commit }
        if same && commit.isCommit { return }
        if !same { files = nil; message = ""; signature = nil }
        if !keepFile { closeFile() }
        detailStamp += 1
        let stamp = detailStamp
        // On its own, because checking a key can be slow and the files shouldn't wait for it.
        if commit.isCommit {
            Task {
                let (found, home) = await Git.background { (RepoReader.signature(of: commit.id, in: repo.id), RepoReader.gitHub(repo)) }
                if stamp == detailStamp { gitHub = home; lastSignature = found; signature = found }
            }
        }
        Task {
            let result = await Git.background { () -> (String, [FileChange]) in
                (commit.isCommit ? RepoReader.message(of: commit.id, in: repo.id) : "", RepoReader.files(of: commit, in: repo))
            }
            guard stamp == detailStamp else { return }
            message = result.0
            files = result.1
            if keepFile, let file {
                if let now = result.1.first(where: { $0.path == file.path }) { open(now) } else { closeFile() }
            }
        }
    }

    func select(id: String) {
        guard let i = layout.index[id] else { return }
        select(layout.rows[i].commit)
        scrollTo(i)
    }

    func open(_ change: FileChange) {
        guard let repo, let commit = selected else { return }
        if file?.path != change.path { diff = nil }
        file = change
        Task {
            let result = await Git.background { RepoReader.diff(of: change, commit: commit, in: repo) }
            if file == change, selected?.id == commit.id { diff = result }
        }
    }

    func closeFile() { file = nil; diff = nil }

    private func scrollTo(_ row: Int) {
        scrollStamp += 1
        scroll = Scroll(row: row, stamp: scrollStamp)
    }

    private func whenLoaded(_ work: @escaping () -> Void) {
        if layout.rows.isEmpty { waiting = work } else { work() }
    }

    /// Light up one branch and fade the rest.
    func focus(_ ref: Ref) {
        whenLoaded { [self] in
            let rows = layout.rows(ofBranchAt: ref.target, trunkTip: repo?.trunkTip)
            guard let top = rows.min() else { return }
            focused = Focus(title: ref.name, tip: ref.target, rows: rows)
            scrollTo(top)
        }
    }

    func unfocus() { focused = nil }

    func reveal(_ tree: Worktree) {
        whenLoaded { [self] in
            focused = nil
            if layout.index[tree.wipID] != nil { select(id: tree.wipID) } else if let head = tree.head { select(id: head) }
        }
    }

    /// Escape backs out one step at a time.
    func escape() {
        if file != nil { closeFile() } else if selected != nil { clearSelection() }
        else if focused != nil { unfocus() } else if !query.isEmpty { query = "" }
    }

    // MARK: Searching

    private func search(jump: Bool = true) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { matches = nil; return }
        matches = layout.rows.indices.filter { i in
            let row = layout.rows[i], c = row.commit
            return c.subject.localizedCaseInsensitiveContains(q) || c.author.localizedCaseInsensitiveContains(q)
                || (q.count >= 4 && c.isCommit && c.id.hasPrefix(q.lowercased()))
                || row.refs.contains { $0.name.localizedCaseInsensitiveContains(q) }
                || (!c.isCommit && repo?.worktrees.first { $0.wipID == c.id }?.label.localizedCaseInsensitiveContains(q) == true)
        }
        if jump, let first = matches?.first { scrollTo(first) }
    }

    func nextMatch(_ step: Int = 1) {
        guard let matches, !matches.isEmpty else { return }
        let at = selected.flatMap { layout.index[$0.id] }.flatMap { matches.firstIndex(of: $0) }
        let next = at.map { ($0 + step + matches.count) % matches.count } ?? 0
        select(layout.rows[matches[next]].commit)
        scrollTo(matches[next])
    }

    // MARK: Colours

    func color(of ref: Ref) -> NSColor {
        if let tree = repo?.worktree(for: ref.name), let strand = layout.strand(at: tree.wipID) { return Theme.color(strand) }
        return Theme.color(layout.strand(at: ref.target))
    }
    func color(of tree: Worktree) -> NSColor {
        Theme.color(layout.strand(at: tree.wipID) ?? layout.strand(at: tree.head))
    }
}

/// Tells us which folders changed, about a second after they do.
final class Watcher {
    private var stream: FSEventStreamRef?
    private let changed: @MainActor (Set<String>) -> Void
    private static let noise = ["/node_modules/", "/.git/objects/", "/.git/lfs/", "/.next/", "/.build/", "/DerivedData/", "/.turbo/", "/.cache/"]

    init(paths: [String], changed: @escaping @MainActor (Set<String>) -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            let me = Unmanaged<Watcher>.fromOpaque(info!).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let useful = Set(list.map { $0.hasSuffix("/") ? $0 : $0 + "/" }.filter { p in !Watcher.noise.contains { p.contains($0) } })
            if !useful.isEmpty { MainActor.assumeIsolated { me.changed(useful) } }
        }
        stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.8,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

/// Places to open a folder in, limited to the apps on this Mac. Every app here opens a folder it's handed: Alacritty
/// and WezTerm aren't, because they start in the home folder whatever they're given.
enum Opener {
    struct App: Identifiable { var id: String; var name: String; var url: URL }
    static let apps: [App] = [
        // editors
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "dev.zed.Zed", "dev.zed.Zed-Preview", "com.sublimetext.4", "com.sublimetext.3",
        "com.panic.Nova", "com.barebones.bbedit", "com.macromates.TextMate", "com.coteditor.CotEditor", "com.apple.dt.Xcode",
        // JetBrains and Android Studio
        "com.jetbrains.WebStorm", "com.jetbrains.intellij", "com.jetbrains.intellij.ce", "com.jetbrains.pycharm",
        "com.jetbrains.pycharm.ce", "com.jetbrains.goland", "com.jetbrains.rustrover", "com.jetbrains.PhpStorm",
        "com.jetbrains.rubymine", "com.jetbrains.CLion", "com.jetbrains.rider", "com.google.android.studio",
        // git apps
        "com.DanPristupov.Fork", "com.fournova.Tower3", "com.github.GitHubClient", "com.torusknot.SourceTreeNotMAS",
        // terminals
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
    ].compactMap { id in
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
            App(id: id, name: $0.deletingPathExtension().lastPathComponent, url: $0)
        }
    }
    static func open(_ path: String, in app: App) {
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration())
    }
    static func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
