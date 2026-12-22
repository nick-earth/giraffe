import Foundation

/// Runs the git command line tool. Everything here only reads: optional locks are
/// off, so even `git status` leaves the index untouched. The one exception is
/// Fetcher, below, which runs only when asked to or when the setting is on.
enum Git {
    static let executable: String? = {
        let known = ["/opt/homebrew/bin/git", "/usr/local/bin/git",
                     "/Library/Developer/CommandLineTools/usr/bin/git",
                     "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
        if let hit = known.first(where: FileManager.default.isExecutableFile) { return hit }
        // /usr/bin/git is a stub that pops up an installer unless developer tools exist.
        guard let dir = launch("/usr/bin/xcode-select", ["-p"], in: "/", timeout: 5)?.text
            .trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty else { return nil }
        let path = dir + "/usr/bin/git"
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }()

    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    #if SNAPSHOT
    /// The filming build can give git a pretend home (GIRAFFE_GIT_HOME), so the demo's signing key counts as trusted.
    private static let home = ProcessInfo.processInfo.environment["GIRAFFE_GIT_HOME"] ?? NSHomeDirectory()
    #else
    private static let home = NSHomeDirectory()
    #endif

    private static let environment: [String: String] = [
        "HOME": home,
        "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        "LC_ALL": "C",
        "GIT_OPTIONAL_LOCKS": "0",
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_NO_LAZY_FETCH": "1",
        "GIT_ALLOW_PROTOCOL": "none",   // reading never goes to the network, even in a git too old for the line above
        "GIT_LITERAL_PATHSPECS": "1",
        "GIT_PAGER": "cat",
    ]

    /// fsmonitor can run a program named by the repository, so it stays off.
    private static let options = ["-c", "core.fsmonitor=false", "-c", "log.showSignature=false",
                                  "-c", "core.quotePath=false", "-c", "color.ui=false",
                                  "-c", "diff.noprefix=false", "-c", "diff.mnemonicPrefix=false",
                                  "-c", "core.bigFileThreshold=50m"]   // bigger files aren't compared line by line

    /// `cut` means there was more than the limit asked for, and the rest was never read.
    struct Output { var data: Data; var ok: Bool; var cut = false; var text: String { String(decoding: data, as: UTF8.self) } }

    static func run(_ args: [String], in dir: String, timeout: Double = 60, limit: Int = .max, overriding settings: [(String, String)] = []) -> Output? {
        guard let executable else { return nil }
        return launch(executable, options + args, in: dir, timeout: timeout, limit: limit, extra: variables(settings))
    }

    /// Output text, or nil if the command failed.
    static func text(_ args: [String], in dir: String) -> String? {
        guard let out = run(args, in: dir), out.ok else { return nil }
        return out.text
    }

    /// Settings that beat the repository's own. Passed as variables because `-c` can't hold a name with "=" in it.
    static func variables(_ settings: [(String, String)]) -> [String: String] {
        guard !settings.isEmpty else { return [:] }
        var result = ["GIT_CONFIG_COUNT": "\(settings.count)"]
        for (i, pair) in settings.enumerated() { result["GIT_CONFIG_KEY_\(i)"] = pair.0; result["GIT_CONFIG_VALUE_\(i)"] = pair.1 }
        return result
    }

    fileprivate static func launch(_ path: String, _ args: [String], in dir: String, timeout: Double, limit: Int = .max,
                                   extra: [String: String] = [:], withErrors: Bool = false,
                                   watch: ((Data) -> Void)? = nil) -> Output? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.currentDirectoryURL = URL(fileURLWithPath: dir)
        process.environment = environment.merging(extra) { $1 }
        process.standardOutput = pipe
        process.standardError = withErrors ? pipe : FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        // waitUntilExit polls and adds ~80ms a call, so wait on the exit callback instead.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return nil }

        let deadline = DispatchTime.now() + timeout, fd = pipe.fileHandleForReading.fileDescriptor
        var data = Data(), cut = false, late = false
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let now = DispatchTime.now()
            guard now < deadline else { late = true; break }
            var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let n = poll(&ready, 1, Int32(min(60_000, (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000 + 1)))
            if n == 0 || (n < 0 && errno == EINTR) { continue }
            let count = read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard n > 0, count > 0 else { break }
            let chunk = Data(buffer[..<count])
            data.append(chunk)
            watch?(chunk)
            if data.count >= limit { cut = true; break }
        }
        if cut || late || exited.wait(timeout: deadline) == .timedOut {
            // Whatever git started would outlive it, so stop that too. Git gets a moment to tidy up after itself.
            let family = descendants(of: process.processIdentifier)
            process.terminate()
            if exited.wait(timeout: .now() + 1) == .timedOut { kill(process.processIdentifier, SIGKILL); exited.wait() }
            for pid in family { kill(pid, SIGKILL) }
            return Output(data: data, ok: cut, cut: cut)
        }
        return Output(data: data, ok: process.terminationStatus == 0 && process.terminationReason == .exit)
    }

    private static func descendants(of pid: pid_t) -> [pid_t] {
        var list = [pid_t](repeating: 0, count: 256)
        let count = Int(proc_listchildpids(pid, &list, Int32(list.count * MemoryLayout<pid_t>.size)))
        return list.prefix(max(0, count)).filter { $0 > 0 }.flatMap { [$0] + descendants(of: $0) }
    }

    /// Background queue with a cap, so 50 projects don't start 50 git processes at once.
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = max(4, ProcessInfo.processInfo.activeProcessorCount - 2)
        q.qualityOfService = .userInitiated
        return q
    }()

    static func background<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { done in queue.addOperation { done.resume(returning: work()) } }
    }
}

// MARK: - Settings a repository can't be trusted with

/// Git lets a repository's own settings name programs to run. Opening a project in Giraffe must
/// never run one, so only the Mac owner's settings (global and system) get a say in that.
enum Trust {
    struct Setting { var mine: Bool; var key: String; var value: String }

    /// Nil if the settings couldn't be read, in which case nothing that depends on them should run.
    static func settings(in dir: String, matching pattern: String) -> [Setting]? {
        guard let out = Git.run(["config", "--show-scope", "-z", "--get-regexp", pattern], in: dir) else { return nil }
        if !out.ok {   // "nothing matched" is also a failure, so make sure the settings can be read at all
            return Git.run(["config", "--list", "--name-only"], in: dir)?.ok == true ? [] : nil
        }
        let parts = out.text.components(separatedBy: "\0")
        return stride(from: 0, to: parts.count - 1, by: 2).compactMap { i in
            guard parts[i] != "command" else { return nil }   // our own
            let pair = parts[i + 1].split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            // A name on its own means "true".
            return Setting(mine: parts[i] == "global" || parts[i] == "system", key: pair[0], value: pair.count > 1 ? pair[1] : "true")
        }
    }

    /// Puts back the owner's value, or a harmless one, for everything the repository set.
    private static func restore(_ all: [Setting], _ harmless: (String) -> String) -> [(String, String)] {
        Set(all.filter { !$0.mine }.map(\.key)).sorted().map { key in (key, all.last { $0.mine && $0.key == key }?.value ?? harmless(key)) }
    }

    /// Hooks can live in settings too, where core.hooksPath doesn't reach them.
    private static func noHooks(_ all: [Setting]) -> [(String, String)] {
        Set(all.map(\.key).filter { $0.hasPrefix("hook.") }.compactMap { key in
            key.lastIndex(of: ".").map { String(key[..<$0]) + ".enabled" }.flatMap { $0 == "hook.enabled" ? nil : $0 }
        }).sorted().map { ($0, "false") }
    }

    /// For commands that look at files on disk, which git passes through "filter" programs. Nil means don't run it.
    static func forFiles(in dir: String) -> [(String, String)]? {
        guard let all = settings(in: dir, matching: "^(filter|hook|lfs\\.extension)\\.") else { return nil }
        let filters = all.filter { $0.key.hasPrefix("filter.") }
        func harmless(_ key: String) -> String { key.hasSuffix(".required") ? "false" : "" }
        // Git LFS runs the programs its extensions name, so if the repository adds one, go without filters altogether.
        if all.contains(where: { !$0.mine && $0.key.hasPrefix("lfs.extension.") }) {
            return Set(filters.map(\.key)).sorted().map { ($0, harmless($0)) } + noHooks(all)
        }
        return restore(filters, harmless) + noHooks(all)
    }

    /// For checking signatures: whose keys count is up to the Mac's owner, not the repository being checked.
    static func forSignatures(in dir: String) -> [(String, String)]? {
        settings(in: dir, matching: "^gpg\\.(ssh\\.(allowedsignersfile|revocationfile)|mintrustlevel)$").map { all in
            restore(all) { $0 == "gpg.mintrustlevel" ? "undefined" : "/dev/null" }
        }
    }

    /// For fetching. Nil if the repository names a program to run, or weakens the checks that protect a saved password.
    static func forFetching(in dir: String) -> [(String, String)]? {
        let pattern = "^(hook\\..*|core\\.(sshcommand|gitproxy|askpass|alternaterefscommand)|credential\\.(.*\\.)?helper|remote\\..*\\.(uploadpack|vcs)"
            + "|http\\.(.*\\.)?(sslverify|sslcainfo|sslcapath|cookiefile|savecookies))$"
        guard let all = settings(in: dir, matching: pattern) else { return nil }
        for setting in all where !setting.mine && !setting.key.hasPrefix("hook.") && !isOrdinary(setting) { return nil }
        return noHooks(all)
    }

    /// Everyday per-project settings that can't run anything new, like using a work SSH key.
    private static func isOrdinary(_ s: Setting) -> Bool {
        if s.key == "core.sshcommand" {
            return s.value.range(of: #"^ssh( +-i +[A-Za-z0-9_./~+@-]+| +-o +IdentitiesOnly=yes| +-F +/dev/null)*$"#, options: .regularExpression) != nil
        }
        if s.key.hasPrefix("credential.") {
            return ["", "osxkeychain", "cache", "manager", "!gh auth git-credential", "!/opt/homebrew/bin/gh auth git-credential", "!/usr/local/bin/gh auth git-credential"].contains(s.value)
        }
        if s.key.hasSuffix(".uploadpack") { return s.value == "git-upload-pack" }
        if s.key.hasSuffix(".sslverify") { return ["true", "yes", "on", "1"].contains(s.value.lowercased()) }
        return false
    }
}

// MARK: - Fetching

/// Downloads new commits into the remote's branches (origin/…). It never changes files,
/// local branches or uncommitted work, never deletes anything, and never asks for a password.
enum Fetcher {
    enum Problem: Equatable {
        case signIn, unreachable, unsafeSetup, ownPrograms, other
        var text: String {
            switch self {
            case .signIn: "couldn’t sign in, try git fetch in Terminal"
            case .unreachable: "couldn’t reach the remote"
            case .unsafeSetup: "not fetched, this remote would overwrite local branches"
            case .ownPrograms: "not fetched, this project’s git settings aren’t safe to run automatically"
            case .other: "fetch failed, try git fetch in Terminal"
            }
        }
    }

    /// How far along a fetch is.
    enum Progress: Equatable {
        /// Waiting on the server, which can't be measured.
        case connecting
        case downloading(Int)
        /// The whole fetch, 0 to 1. Nil while it can't be measured.
        var fraction: Double? { if case .downloading(let percent) = self { Double(percent) / 100 } else { nil } }
        var text: String { if case .downloading(let percent) = self { "fetching \(percent)%" } else { "fetching…" } }
    }

    /// Reads git's own progress lines, which it rewrites in place and can split anywhere.
    struct ProgressReader {
        private var rest = ""
        mutating func read(_ chunk: Data) -> Progress? {
            let lines = (rest + String(decoding: chunk, as: UTF8.self)).split(omittingEmptySubsequences: false) { $0 == "\r" || $0 == "\n" || $0 == "\r\n" }
            rest = lines.last.map { String($0.suffix(400)) } ?? ""
            return lines.dropLast().lazy.reversed().compactMap { Self.parse(String($0)) }.first
        }
        static func parse(_ line: String) -> Progress? {
            func percent(_ label: String) -> Int? {
                guard line.hasPrefix(label + ":"), let end = line.firstIndex(of: "%") else { return nil }
                return Int(line[..<end].dropFirst(label.count + 1).trimmingCharacters(in: .whitespaces))
            }
            // Downloading is nearly all of it; piecing the result together is the last tenth.
            if let p = percent("Receiving objects") ?? percent("Unpacking objects") { return .downloading(p * 9 / 10) }
            if let p = percent("Resolving deltas") { return .downloading(90 + p / 10) }
            return nil
        }
    }

    /// Kept apart from the reading queue, so a slow server can't hold up the graph.
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .utility
        return q
    }()

    /// `report` is called off the main thread: once when the fetch really starts, then each time the number moves.
    static func fetch(_ dir: String, remotes: [String], report: @escaping (Progress) -> Void) async -> Problem? {
        await withCheckedContinuation { done in queue.addOperation { done.resume(returning: run(dir, remotes, report: report)) } }
    }

    static func run(_ dir: String, _ remotes: [String], report: @escaping (Progress) -> Void = { _ in }) -> Problem? {
        guard let git = Git.executable else { return .other }
        guard let safe = Trust.forFetching(in: dir) else { return .ownPrograms }
        var problem: Problem?
        for remote in remotes {
            var reader = ProgressReader(), last = Progress.connecting
            report(last)
            let specs = (Git.text(["config", "--get-all", "remote.\(remote).fetch"], in: dir) ?? "").split(separator: "\n").map(String.init)
            guard isSafe(specs) else { problem = problem ?? .unsafeSetup; continue }
            let ssh = Git.text(["config", "--get", "core.sshCommand"], in: dir)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var extra = ["GIT_SSH_COMMAND": (ssh.isEmpty ? "ssh" : ssh) + " -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=10",
                         "GCM_INTERACTIVE": "never", "GIT_ASKPASS": "/usr/bin/false", "SSH_ASKPASS": "/usr/bin/false", "GIT_NO_LAZY_FETCH": "0",
                         "GIT_ALLOW_PROTOCOL": "https:http:ssh:git:file:codecommit"]   // not ext::, which runs a command
            extra.merge(Git.variables(safe)) { $1 }
            for key in ["SSH_AUTH_SOCK", "USER", "LOGNAME", "TMPDIR"] { extra[key] = ProcessInfo.processInfo.environment[key] }
            let args = ["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "gc.auto=0", "-c", "maintenance.auto=false",
                        "-c", "fetch.writeCommitGraph=false", "-c", "http.lowSpeedLimit=500", "-c", "http.lowSpeedTime=20",
                        "fetch", "--no-prune", "--no-recurse-submodules", "--progress", "--", remote]
            guard let out = Git.launch(git, args, in: dir, timeout: 180, extra: extra, withErrors: true, watch: { chunk in
                if let now = reader.read(chunk), now != last { last = now; report(now) }
            }) else { return .other }
            if !out.ok { problem = explain(out.text) }
        }
        return problem
    }

    /// Every refspec must land under refs/remotes. A mirror's "+refs/*:refs/*" would replace local branches.
    static func isSafe(_ specs: [String]) -> Bool {
        let wanted = specs.filter { !$0.hasPrefix("^") }
        return !wanted.isEmpty && wanted.allSatisfy { spec in
            let parts = spec.split(separator: ":", maxSplits: 1)
            return parts.count == 2 && parts[1].hasPrefix("refs/remotes/")
        }
    }

    static func explain(_ output: String) -> Problem {
        let text = output.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if has(["could not resolve", "timed out", "unreachable", "connection refused", "failed to connect", "couldn't connect", "operation too slow", "no route"]) { return .unreachable }
        if has(["authentication failed", "could not read username", "could not read password", "permission denied", "host key verification", "repository not found", "terminal prompts disabled", "error: 403", "error: 401"]) { return .signIn }
        return .other
    }
}

// MARK: - Finding projects

enum Scanner {
    private static let skipped: Set<String> = [
        "node_modules", "Library", "Pods", "DerivedData", "vendor", "venv", "target",
        "dist", "build", "Applications", "__pycache__", "bower_components",
    ]

    struct Found { var gitDir: String; var path: String; var root: String }

    /// Every repository under `root`. Linked worktrees resolve to the project they belong to.
    static func repositories(under root: String, depth: Int = 5) -> [Found] {
        var found: [String: Found] = [:]
        func visit(_ dir: String, _ level: Int) {
            if let git = commonDir(of: dir) {
                if found[git] == nil {
                    found[git] = Found(gitDir: git, path: home(ofGitDir: git, seenAt: dir), root: root)
                }
                if level > 0 { return }   // the chosen folder may itself be a repo holding others
            }
            guard level < depth,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
            for name in names where !name.hasPrefix(".") && !skipped.contains(name) {
                let path = dir + "/" + name
                var info = stat()
                // lstat, so links can't lead us in circles
                guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
                if name.hasSuffix(".app") || name.hasSuffix(".photoslibrary") { continue }
                visit(path, level + 1)
            }
        }
        visit(root, 0)
        return found.values.sorted { $0.path < $1.path }
    }

    /// The shared git directory for a checkout, or nil if this isn't one.
    static func commonDir(of dir: String) -> String? {
        let fm = FileManager.default
        let dot = dir + "/.git"
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: dot, isDirectory: &isDir) {
            if isDir.boolValue { return fm.fileExists(atPath: dot + "/HEAD") ? canonical(dot) : nil }
            guard let git = linkedGitDir(dot) else { return nil }
            if git.contains("/.git/modules/") { return nil }   // submodule, part of its parent
            return canonical(commonDir(ofGitDir: git))
        }
        let bare = ["/HEAD", "/objects", "/refs"].allSatisfy { fm.fileExists(atPath: dir + $0) }
        return bare ? canonical(dir) : nil
    }

    /// Follows a `.git` file ("gitdir: …") to the directory it names.
    static func linkedGitDir(_ file: String) -> String? {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8), text.hasPrefix("gitdir:") else { return nil }
        let target = text.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
        let full = target.hasPrefix("/") ? target : (file as NSString).deletingLastPathComponent + "/" + target
        return FileManager.default.fileExists(atPath: full + "/HEAD") ? full : nil
    }

    static func commonDir(ofGitDir git: String) -> String {
        guard let text = try? String(contentsOfFile: git + "/commondir", encoding: .utf8) else { return git }
        let target = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return target.hasPrefix("/") ? target : git + "/" + target
    }

    static func canonical(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    private static func home(ofGitDir git: String, seenAt dir: String) -> String {
        let name = (git as NSString).lastPathComponent
        return name == ".git" || name == ".bare" ? (git as NSString).deletingLastPathComponent : 
            (git == canonical(dir) ? git : canonical(dir))
    }
}

// MARK: - Reading a project

enum RepoReader {
    private static let sep = "\u{1f}"

    /// `previous` is what was read last time, kept for any checkout git can't read right now.
    static func summary(_ found: Scanner.Found, previous: Repo? = nil) -> Repo {
        let parent = (found.path as NSString).deletingLastPathComponent
        let root = Scanner.canonical(found.root)
        var name = (found.path as NSString).lastPathComponent
        if name.hasSuffix(".git"), name.count > 4 { name.removeLast(4) }
        var repo = Repo(id: found.gitDir, path: found.path, name: name,
                        group: parent.hasPrefix(root + "/") ? String(parent.dropFirst(root.count + 1)) : "")
        guard let refs = readRefs(found.gitDir) else {
            repo.failure = Git.executable == nil ? "Git isn't installed" : "Git couldn't read this project"
            return repo
        }
        repo.refs = refs
        repo.worktrees = readWorktrees(found.gitDir, previous: previous?.worktrees ?? [])
        repo.remotes = (Git.text(["remote"], in: found.gitDir) ?? "").split(separator: "\n").map(String.init)
        repo.stashes = readStashes(found.gitDir)
        findTrunk(&repo)
        repo.divergence = readDivergence(repo)

        let times = repo.locals.map(\.date) + repo.worktrees.flatMap { [$0.lastEdit, $0.claudeSeen].compactMap { $0 } }
        repo.lastActivity = (times.max() ?? refs.map(\.date).max()).map { min($0, Date()) }
        repo.lastFetch = readLastFetch(found.gitDir)
        return repo
    }

    static func graph(_ repo: Repo, limit: Int, remotes: Bool = true, tags: Bool = true) -> GraphLayout {
        let refs = repo.refs.filter { $0.kind == .local || ($0.kind == .remote ? remotes : tags) }
        var commits = readLog(repo, limit: limit, remotes: remotes, tags: tags)
        let truncated = commits.count >= limit

        // Stashes slot in by date, but always above the commit they were made on.
        var index: [String: Int] = [:]
        for (i, c) in commits.enumerated() { index[c.id] = i }
        for stash in repo.stashes.sorted(by: { $0.date < $1.date }) {
            guard let base = stash.parents.first.flatMap({ index[$0] }) else { continue }
            let byDate = commits.firstIndex { $0.date <= stash.date } ?? commits.count
            let baseNow = commits[base...].firstIndex { $0.id == stash.parents[0] } ?? base
            commits.insert(stash, at: min(byDate, baseNow))
        }

        let wips = repo.worktrees.filter(\.isDirty).sorted { ($0.lastEdit ?? .distantPast) > ($1.lastEdit ?? .distantPast) }
            .map { tree in
                Commit(id: tree.wipID, parents: tree.head.map { [$0] } ?? [],
                       date: tree.lastEdit ?? Date(),
                       subject: plural(tree.changes.count, "uncommitted change"),
                       kind: .wip(worktree: tree.path))
            }
        return GraphLayout(commits: wips + commits, repo: repo, refs: refs, truncated: truncated)
    }

    /// Git rewrites FETCH_HEAD on every fetch, and each worktree has its own.
    static func readLastFetch(_ dir: String) -> Date? {
        let trees = (try? FileManager.default.contentsOfDirectory(atPath: dir + "/worktrees")) ?? []
        return ([dir] + trees.map { dir + "/worktrees/" + $0 }).compactMap { place in
            var info = stat()
            return stat(place + "/FETCH_HEAD", &info) == 0 ? Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)) : nil
        }.max()
    }

    static func readRefs(_ dir: String) -> [Ref]? {
        func fields(_ patterns: [String], _ extra: String) -> [[String]]? {
            let format = ["%(refname)", "%(objectname)", "%(*objectname)", "%(committerdate:unix)",
                          "%(*committerdate:unix)", "%(symref)", "%(contents:subject)"].joined(separator: "%1f") + extra
            return Git.text(["for-each-ref", "--format=" + format] + patterns, in: dir)?
                .split(separator: "\n").map { $0.components(separatedBy: sep) }.filter { $0.count >= 7 }
        }
        func make(_ f: [String], _ kind: RefKind, _ prefix: String) -> Ref? {
            guard f[5].isEmpty, f[0].hasPrefix(prefix) else { return nil }
            guard let time = Double(f[4].isEmpty ? f[3] : f[4]) else { return nil }  // tags on non-commits
            return Ref(kind: kind, name: String(f[0].dropFirst(prefix.count)), target: f[2].isEmpty ? f[1] : f[2],
                       date: Date(timeIntervalSince1970: time), subject: f[6])
        }
        guard let heads = fields(["refs/heads"], "%1f%(upstream:short)%1f%(upstream:track)") else { return nil }
        let locals = heads.compactMap { f -> Ref? in
            guard var ref = make(f, .local, "refs/heads/") else { return nil }
            if f.count >= 9, !f[7].isEmpty {
                ref.upstream = f[7]
                ref.upstreamGone = f[8].contains("gone")
                for part in f[8].trimmingCharacters(in: ["[", "]"]).components(separatedBy: ", ") {
                    if part.hasPrefix("ahead ") { ref.toPush = Int(part.dropFirst(6)) ?? 0 }
                    if part.hasPrefix("behind ") { ref.toPull = Int(part.dropFirst(7)) ?? 0 }
                }
            }
            return ref
        }
        let others = fields(["refs/remotes", "refs/tags"], "") ?? []
        return locals + others.compactMap { make($0, .remote, "refs/remotes/") ?? make($0, .tag, "refs/tags/") }
    }

    static func readWorktrees(_ dir: String, previous: [Worktree] = []) -> [Worktree] {
        guard let text = Git.text(["worktree", "list", "--porcelain"], in: dir) else { return [] }
        let fm = FileManager.default
        return text.components(separatedBy: "\n\n").enumerated().compactMap { i, block in
            var tree = Worktree(path: "", isMain: i == 0)
            for line in block.split(separator: "\n") {
                if line.hasPrefix("worktree ") { tree.path = String(line.dropFirst(9)) }
                if line.hasPrefix("HEAD ") { tree.head = String(line.dropFirst(5)) }
                if line.hasPrefix("branch refs/heads/") { tree.branch = String(line.dropFirst(18)) }
                if line == "bare" { return nil }
            }
            guard !tree.path.isEmpty else { return nil }
            if tree.head?.allSatisfy({ $0 == "0" }) == true { tree.head = nil }
            guard fm.fileExists(atPath: tree.path + "/.git") || i == 0 else {
                tree.missing = true
                return tree
            }
            // A failed status says nothing about the files, so don't let the checkout look clean for a moment.
            if !readStatus(&tree), let old = previous.first(where: { $0.path == tree.path }) {
                tree.changes = old.changes
                tree.lastEdit = old.lastEdit
            }
            readOperation(&tree)
            tree.claudeSeen = ClaudeActivity.lastSeen(in: tree.path)
            return tree
        }
    }

    @discardableResult
    static func readStatus(_ tree: inout Worktree) -> Bool {
        // Submodules have settings of their own, so compare which commit they're on without going inside.
        guard let safe = Trust.forFiles(in: tree.path),
              let out = Git.run(["status", "--porcelain=v2", "-z", "--untracked-files=normal", "--ignore-submodules=dirty"], in: tree.path, overriding: safe), out.ok else { return false }
        tree.changes = parseStatus(out.text)
        var newest: Date?
        for change in tree.changes.prefix(400) {
            var info = stat()
            guard lstat(tree.path + "/" + change.path, &info) == 0 else { continue }
            let date = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
            newest = max(newest ?? date, date)
        }
        tree.lastEdit = newest.map { min($0, Date()) }
        return true
    }

    static func parseStatus(_ text: String) -> [FileChange] {
        var result: [FileChange] = []
        var entries = text.components(separatedBy: "\0").makeIterator()
        while let entry = entries.next() {
            guard let type = entry.first else { continue }
            func field(_ n: Int) -> String {
                let parts = entry.split(separator: " ", maxSplits: n, omittingEmptySubsequences: false)
                return parts.count > n ? String(parts[n]) : ""
            }
            func letter() -> Character {
                // The second word only: field(1) would run on to the end of the line.
                let xy = Array(entry.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).dropFirst().first ?? "")
                guard xy.count == 2 else { return "M" }
                return xy[1] != "." ? xy[1] : xy[0]
            }
            switch type {
            case "1": result.append(FileChange(path: field(8), status: letter()))
            case "2": result.append(FileChange(path: field(9), oldPath: entries.next(), status: "R"))
            case "u": result.append(FileChange(path: field(10), status: "U"))
            case "?": result.append(FileChange(path: String(entry.dropFirst(2)), status: "?"))
            default: break
            }
        }
        return result
    }

    private static func readOperation(_ tree: inout Worktree) {
        let dot = tree.path + "/.git"
        let git = Scanner.linkedGitDir(dot) ?? dot
        let signs = [("rebase-merge", "Rebasing"), ("rebase-apply", "Rebasing"), ("MERGE_HEAD", "Merging"),
                     ("CHERRY_PICK_HEAD", "Cherry-picking"), ("REVERT_HEAD", "Reverting"), ("BISECT_LOG", "Bisecting")]
        guard let sign = signs.first(where: { FileManager.default.fileExists(atPath: git + "/" + $0.0) }) else { return }
        tree.operation = sign.1
        if let name = try? String(contentsOfFile: git + "/" + sign.0 + "/head-name", encoding: .utf8), name.hasPrefix("refs/heads/") {
            tree.rebasing = name.dropFirst(11).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func readStashes(_ dir: String) -> [Commit] {
        guard FileManager.default.fileExists(atPath: dir + "/refs/stash")
                || FileManager.default.fileExists(atPath: dir + "/logs/refs/stash"),
              let text = Git.text(["log", "-g", "-z", "--format=%H%x1f%P%x1f%ct%x1f%gd%x1f%gs", "refs/stash", "--"], in: dir)
        else { return [] }
        return text.split(separator: "\0").compactMap { record in
            let f = record.components(separatedBy: sep)
            guard f.count >= 5, let time = Double(f[2]) else { return nil }
            // "On main: message" or "WIP on main: 1a2b3c subject"
            let cut = f[4].range(of: ": ").map { String(f[4][$0.upperBound...]) } ?? f[4]
            return Commit(id: f[0], parents: Array(f[1].split(separator: " ").map(String.init).prefix(1)),
                          date: Date(timeIntervalSince1970: time), subject: f[4].hasPrefix("WIP on ") ? f[4] : cut,
                          kind: .stash(name: f[3]))
        }
    }

    static func findTrunk(_ repo: inout Repo) {
        let locals = Dictionary(repo.locals.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let remotes = repo.refs.filter { $0.kind == .remote }
        func remote(_ name: String) -> Ref? {
            remotes.first { $0.name == "origin/" + name } ?? remotes.first { $0.shortName == name }
        }
        var name: String?
        if let head = Git.text(["symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD"], in: repo.id)?
            .trimmingCharacters(in: .whitespacesAndNewlines), head.hasPrefix("origin/") {
            name = String(head.dropFirst(7))
        }
        if name == nil || (locals[name!] == nil && remote(name!) == nil) {
            name = ["main", "master", "trunk", "develop"].first { locals[$0] != nil || remote($0) != nil }
                ?? repo.mainWorktree?.branch ?? repo.locals.first?.name
        }
        repo.defaultBranch = name
        guard let name else { repo.trunkTip = repo.mainWorktree?.head; return }
        let local = locals[name], far = remote(name)
        repo.trunkTip = local?.target ?? far?.target ?? repo.mainWorktree?.head
        if let local, let far, local.target != far.target,
           Git.run(["merge-base", "--is-ancestor", local.target, far.target], in: repo.id)?.ok == true {
            repo.trunkTip = far.target
        }
    }

    /// The distance between two commits never changes, so it only needs working out once.
    private static var distances: [String: Divergence] = [:]
    private static let distanceLock = NSLock()

    /// How far each local branch has moved from the trunk.
    static func readDivergence(_ repo: Repo) -> [String: Divergence] {
        guard let trunk = repo.trunkTip else { return [:] }
        let locals = repo.locals.sorted { $0.date > $1.date }
        var known: [String: Divergence] = distanceLock.withLock {
            Dictionary(locals.compactMap { ref in distances[trunk + ref.target].map { (ref.target, $0) } }, uniquingKeysWith: { a, _ in a })
        }
        known[trunk] = Divergence(ahead: 0, behind: 0)
        var fresh: [String: Divergence] = [:]
        // With many to find, one pass over the history beats asking about each (needs git 2.41).
        if Set(locals.map(\.target)).subtracting(known.keys).count > 12,
           let text = Git.text(["for-each-ref", "--format=%(objectname) %(ahead-behind:\(trunk))", "refs/heads"], in: repo.id) {
            for line in text.split(separator: "\n") {
                let f = line.split(separator: " ")
                if f.count == 3, let ahead = Int(f[1]), let behind = Int(f[2]) { fresh[String(f[0])] = Divergence(ahead: ahead, behind: behind) }
            }
        }
        for ref in locals.prefix(150) where known[ref.target] == nil && fresh[ref.target] == nil {
            guard let text = Git.text(["rev-list", "--left-right", "--count", "\(trunk)...\(ref.target)"], in: repo.id) else { continue }
            let n = text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            if n.count == 2 { fresh[ref.target] = Divergence(ahead: n[1], behind: n[0]) }
        }
        if !fresh.isEmpty {
            distanceLock.withLock {
                if distances.count > 50_000 { distances = [:] }
                for (target, value) in fresh { distances[trunk + target] = value }
            }
        }
        known.merge(fresh) { $1 }
        return Dictionary(locals.compactMap { ref in known[ref.target].map { (ref.name, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    static func readLog(_ repo: Repo, limit: Int, remotes: Bool, tags: Bool) -> [Commit] {
        var tips = Set(repo.worktrees.filter { !$0.missing }.compactMap(\.head))
        if let trunk = repo.trunkTip { tips.insert(trunk) }
        guard !tips.isEmpty || !repo.refs.isEmpty else { return [] }
        let format = ["%H", "%P", "%an", "%ae", "%ct", "%s", "%(trailers:key=Co-Authored-By,valueonly,separator=%x2C)"]
        var args = ["log", "-z", "--date-order", "--max-count=\(limit)", "--format=" + format.joined(separator: "%x1f"), "--branches"]
        if remotes { args.append("--remotes") }
        if tags { args.append("--tags") }
        guard let out = Git.run(args + tips.sorted() + ["--"], in: repo.id), out.ok else { return [] }
        return out.text.split(separator: "\0").compactMap { record in
            let f = record.split(separator: "\u{1f}", omittingEmptySubsequences: false)
            guard f.count >= 7, let time = Double(f[4]) else { return nil }
            return Commit(id: String(f[0]), parents: f[1].split(separator: " ").map(String.init),
                          author: String(f[2]), email: String(f[3]), date: Date(timeIntervalSince1970: time),
                          subject: String(f[5]),
                          byClaude: f[2] == "Claude" || f[6].range(of: "claude", options: .caseInsensitive) != nil)
        }
    }

    // MARK: One commit

    /// What the remote's branches gained since they were at `before`. Commits already on a local branch
    /// don't count, which leaves out your own pushes and anything you've pulled.
    static func arrival(in repo: Repo, since before: Set<String>) -> Arrival? {
        let moved = repo.refs.filter { $0.kind == .remote && !before.contains($0.target) }
        guard !moved.isEmpty, !before.isEmpty else { return nil }
        let args = ["log", "--ignore-missing", "--format=%H%x00%aN"] + Set(moved.map(\.target)).sorted() + ["--not"] + before.sorted() + ["--branches", "--"]
        guard let text = Git.text(args, in: repo.id) else { return nil }
        let lines = text.split(separator: "\n").map { $0.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false).map(String.init) }
        guard !lines.isEmpty else { return nil }
        var authors: [String] = []
        for line in lines where line.count == 2 && !authors.contains(line[1]) { authors.append(line[1]) }
        let ids = Set(lines.compactMap(\.first))
        return Arrival(count: lines.count, authors: authors, branches: moved.filter { ids.contains($0.target) }.map(\.shortName).sorted(), ids: ids)
    }

    /// Looks for a signature in the commit itself, then checks it against this Mac's keys.
    static func signature(of id: String, in dir: String) -> Signature {
        var result = Signature()
        guard let raw = Git.text(["cat-file", "commit", id], in: dir) else { return result }
        let header = raw.range(of: "\n\n").map { raw[..<$0.lowerBound] } ?? raw[...]
        guard let start = header.range(of: "\ngpgsig") else { return result }
        let block = header[start.upperBound...]
        result.kind = block.contains("BEGIN SSH SIGNATURE") ? .ssh : block.contains("BEGIN PGP") ? .pgp : .x509
        if let line = header[..<start.lowerBound].split(separator: "\n").last(where: { $0.hasPrefix("committer ") }),
           let open = line.lastIndex(of: "<"), let close = line.lastIndex(of: ">"), open < close { result.email = line[line.index(after: open)..<close].lowercased() }

        // A repository's settings can name the program that checks signatures, so only ever run known ones.
        let gpg = ["/opt/homebrew/bin/gpg", "/usr/local/bin/gpg", "/usr/local/MacGPG2/bin/gpg"].first(where: FileManager.default.isExecutableFile)
        if result.kind == .x509 || (result.kind == .pgp && gpg == nil) { return result }
        let off = "/usr/bin/false"
        let args = ["-c", "gpg.program=\(gpg ?? off)", "-c", "gpg.openpgp.program=\(gpg ?? off)", "-c", "gpg.x509.program=\(off)",
                    "-c", "gpg.ssh.program=/usr/bin/ssh-keygen", "log", "-1", "--no-patch", "--format=%G?%x00%GS%x00%GF%x00%GK", id, "--"]
        guard let safe = Trust.forSignatures(in: dir), let out = Git.run(args, in: dir, timeout: 15, overriding: safe), out.ok else { return result }
        let parts = out.text.trimmingCharacters(in: .newlines).split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return result }
        switch parts[0] {
        case "G": result.verdict = .good
        case "U": result.verdict = .untrusted
        case "X", "Y": result.verdict = .expired
        case "R": result.verdict = .revoked
        case "B": result.verdict = .bad
        default: result.verdict = .unchecked
        }
        result.signer = parts[1]
        result.key = parts[2].isEmpty ? parts[3] : parts[2]
        return result
    }

    /// Where the project lives on GitHub, if it does. Goes by "origin" first.
    static func gitHub(_ repo: Repo) -> GitHubCheck.Repository? {
        for remote in repo.remotes.sorted(by: { $0 == "origin" && $1 != "origin" }) {
            if let address = Git.text(["remote", "get-url", "--", remote], in: repo.id), let found = GitHubCheck.repository(at: address) { return found }
        }
        return nil
    }

    static func message(of id: String, in dir: String) -> String {
        let full = Git.run(["log", "-1", "--format=%B", id, "--"], in: dir, limit: 200_000)?.text ?? ""
        return full.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Files a commit changed, compared with its first parent.
    static func files(of commit: Commit, in repo: Repo) -> [FileChange] {
        func changes(_ revs: [String], in dir: String, _ command: String = "diff-tree") -> [FileChange] {
            let onDisk = command == "diff"
            guard let safe = onDisk ? Trust.forFiles(in: dir) : [] else { return [] }
            let args = [command, "-r", "-M", "-z", "--raw", "--numstat", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty"]
            guard let out = Git.run(args + revs + ["--"], in: dir, overriding: safe), out.ok else { return [] }
            return parseChanges(out.text)
        }
        switch commit.kind {
        case .wip(let path):
            guard let tree = repo.worktrees.first(where: { $0.path == path }) else { return [] }
            let counted = Dictionary(changes([tree.head ?? Git.emptyTree], in: path, "diff").map { ($0.path, $0) },
                                     uniquingKeysWith: { a, _ in a })
            return tree.changes.map { change in
                var change = change
                change.additions = counted[change.path]?.additions
                change.deletions = counted[change.path]?.deletions
                return change
            }
        case .stash:
            var files = changes([commit.parents.first ?? Git.emptyTree, commit.id], in: repo.id)
            // Untracked files in a stash live in a third parent.
            if let extra = Git.text(["rev-parse", "-q", "--verify", commit.id + "^3"], in: repo.id)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty {
                files += changes([Git.emptyTree, extra], in: repo.id)
            }
            return files
        case .commit:
            return changes([commit.parents.first ?? Git.emptyTree, commit.id], in: repo.id)
        }
    }

    static func parseChanges(_ text: String) -> [FileChange] {
        var order: [String] = [], map: [String: FileChange] = [:]
        var tokens = text.components(separatedBy: "\0").makeIterator()
        while let token = tokens.next() {
            if token.hasPrefix(":") {
                let status = token.split(separator: " ").last?.first ?? "M"
                guard let first = tokens.next() else { break }
                let moved = status == "R" || status == "C"
                let path = moved ? (tokens.next() ?? first) : first
                if map[path] == nil { order.append(path) }
                map[path] = FileChange(path: path, oldPath: moved ? first : nil, status: status)
            } else if !token.isEmpty {
                let f = token.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                guard f.count == 3 else { continue }
                var path = String(f[2])
                if path.isEmpty { _ = tokens.next(); path = tokens.next() ?? "" }
                map[path]?.additions = Int(f[0])
                map[path]?.deletions = Int(f[1])
            }
        }
        return order.compactMap { map[$0] }
    }

    static func diff(of file: FileChange, commit: Commit, in repo: Repo) -> Diff {
        let base = ["diff", "-M", "--no-ext-diff", "--no-textconv", "--no-color", "--ignore-submodules=dirty"]
        let paths = ["--"] + [file.oldPath, file.path].compactMap { $0 }
        // Only the first few thousand lines are shown, so don't read gigabytes to get them.
        func patch(_ revs: [String], in dir: String, _ safe: [(String, String)] = []) -> Git.Output? {
            Git.run(base + revs + paths, in: dir, limit: 4_000_000, overriding: safe).flatMap { $0.ok ? $0 : nil }
        }
        var out: Git.Output?
        switch commit.kind {
        case .wip(let path):
            if file.status == "?" { return Diff.untracked(path + "/" + file.path) }
            let head = repo.worktrees.first { $0.path == path }?.head ?? Git.emptyTree
            if let safe = Trust.forFiles(in: path) { out = patch([head], in: path, safe) }
        case .stash:
            out = patch([commit.parents.first ?? Git.emptyTree, commit.id], in: repo.id)
            if out?.data.isEmpty != false { out = patch([Git.emptyTree, commit.id + "^3"], in: repo.id) }
        case .commit:
            out = patch([commit.parents.first ?? Git.emptyTree, commit.id], in: repo.id)
        }
        return Diff(patch: out?.text ?? "", cut: out?.cut ?? false)
    }
}

// MARK: - Diffs

struct Diff: Equatable {
    enum Kind { case hunk, context, added, removed, note }
    struct Line: Equatable { var kind: Kind; var text: String; var old: Int?; var new: Int? }
    var lines: [Line] = []
    static let cap = 6000

    init(lines: [Line]) { self.lines = lines }

    init(patch: String, cut: Bool = false) {
        var old = 0, new = 0, inHunk = false
        for raw in patch.split(separator: "\n", omittingEmptySubsequences: false) {
            if lines.count >= Diff.cap { note("The rest of this diff is too long to show."); return }
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            if line.hasPrefix("@@") {
                let parts = line.split(separator: " ")
                func start(_ s: Substring) -> Int { Int(s.dropFirst().split(separator: ",").first ?? "") ?? 0 }
                if parts.count > 2 { old = start(parts[1]); new = start(parts[2]) }
                inHunk = true
                let title = line.components(separatedBy: "@@").dropFirst(2).joined(separator: "@@").trimmingCharacters(in: .whitespaces)
                lines.append(Line(kind: .hunk, text: title.isEmpty ? "Line \(new)" : "Line \(new)  \(title)"))
            } else if !inHunk {
                if line.hasPrefix("Binary files") { note("This file is binary, or too big to compare.") }
            } else if line.hasPrefix("+") {
                lines.append(Line(kind: .added, text: String(line.dropFirst()), new: new)); new += 1
            } else if line.hasPrefix("-") {
                lines.append(Line(kind: .removed, text: String(line.dropFirst()), old: old)); old += 1
            } else if line.hasPrefix(" ") {
                lines.append(Line(kind: .context, text: String(line.dropFirst()), old: old, new: new)); old += 1; new += 1
            } else if line.hasPrefix("diff ") {
                inHunk = false
            }
        }
        if cut { note("The rest of this diff is too long to show."); return }
        if lines.isEmpty { note("No text changed. The file was moved, emptied or had its permissions changed.") }
    }

    private mutating func note(_ text: String) { lines.append(Line(kind: .note, text: text)) }

    static func untracked(_ path: String) -> Diff {
        func only(_ text: String) -> Diff { Diff(lines: [Line(kind: .note, text: text)]) }
        if path.hasSuffix("/") {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
            return Diff(lines: [Line(kind: .note, text: "New folder containing \(plural(names.count, "item")):")]
                        + names.prefix(500).map { Line(kind: .added, text: $0) })
        }
        // Don't follow links out of the project, or wait on a pipe that never ends.
        var info = stat()
        guard lstat(path, &info) == 0 else { return only("This file can't be read.") }
        if info.st_mode & S_IFMT == S_IFLNK {
            return only("This is a link to \((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "somewhere that can't be read").")
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return only("This isn't an ordinary file, so there's no text to show.") }
        guard let handle = FileHandle(forReadingAtPath: path) else { return only("This file can't be read.") }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 600_000)) ?? Data()
        if data.prefix(8000).contains(0) { return only("This is a binary file, so there's no text to show.") }
        if data.isEmpty { return only("This new file is empty.") }
        var rows = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
        if rows.last == "" { rows.removeLast() }
        var lines = rows.prefix(cap).enumerated().map { Line(kind: .added, text: $1, new: $0 + 1) }
        if rows.count > cap || data.count >= 600_000 { lines.append(Line(kind: .note, text: "The rest of this file is too long to show.")) }
        return Diff(lines: lines)
    }
}

// MARK: - Claude Code activity

/// Claude Code keeps one transcript folder per working directory. Only file dates are
/// looked at, never what's inside.
enum ClaudeActivity {
    static func folderName(for path: String) -> String {
        String(path.unicodeScalars.map { s in
            s.isASCII && CharacterSet.alphanumerics.contains(s) ? Character(s) : "-"
        })
    }

    static func lastSeen(in path: String) -> Date? {
        let dir = NSHomeDirectory() + "/.claude/projects/" + folderName(for: path)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
        var newest: Double = 0
        for name in names where name.hasSuffix(".jsonl") {
            var info = stat()
            if stat(dir + "/" + name, &info) == 0 { newest = max(newest, Double(info.st_mtimespec.tv_sec)) }
        }
        return newest > 0 ? Date(timeIntervalSince1970: newest) : nil
    }
}

extension Date {
    /// A transcript written to in the last few minutes means a session is working there.
    var isLive: Bool { -timeIntervalSinceNow < 180 }
}
