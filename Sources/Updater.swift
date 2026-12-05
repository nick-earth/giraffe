import AppKit
import Security

/// Keeps Giraffe up to date from its GitHub releases.
///
/// Checking is something people choose: Giraffe asks once, on its second launch, and the answer can be changed in the
/// Giraffe menu. A check only asks GitHub for the newest release; it sends nothing about the person or their projects.
/// An update is installed only if it's signed with the same Apple Developer ID as Giraffe and notarized by Apple, so a
/// tampered download, or a release someone else made, can never replace the app.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    /// Test builds (./build.sh with UPDATE_TEST=1) can be pointed at another feed with GIRAFFE_UPDATE_FEED. Published
    /// builds can't: there it would let anything that can set an environment variable choose what Giraffe is offered.
    #if UPDATE_TEST
    nonisolated private static let override = ProcessInfo.processInfo.environment["GIRAFFE_UPDATE_FEED"].flatMap(URL.init(string:))
    #else
    nonisolated private static let override: URL? = nil
    #endif
    private static let feed = override ?? URL(string: "https://api.github.com/repos/nick-earth/giraffe/releases/latest")!
    /// What an update must be: signed through Apple's Developer ID scheme by Nick's team, this app, and notarized.
    /// "notarized" is checked here as well as by Gatekeeper below, because Gatekeeper can be switched off.
    nonisolated private static let requirement = """
        anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
        and certificate leaf[subject.OU] = "SWL693359D" and identifier "earth.nick.giraffe" and notarized
        """

    private let defaults = UserDefaults.standard
    nonisolated let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    /// nil until the person has been asked.
    @Published var automatic: Bool? {
        didSet { defaults.set(automatic, forKey: "checkForUpdates"); if automatic == true { checkIfDue() } }
    }
    @Published private(set) var busy = false
    private var timer: Timer?

    private init() {
        automatic = defaults.object(forKey: "checkForUpdates") as? Bool
    }

    func start() {
        #if SNAPSHOT
        return
        #else
        removeLeftovers()
        let launches = defaults.integer(forKey: "launches") + 1
        defaults.set(launches, forKey: "launches")
        // Not on the very first launch: that one is for choosing a folder and looking around.
        if automatic == nil && launches >= 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.ask() }
        }
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in Task { @MainActor in Updater.shared.checkIfDue() } }
        #endif
    }

    /// An update that was cut short (the Mac lost power mid-swap, say) can leave a hidden copy beside the app.
    private func removeLeftovers() {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(".Giraffe-") && name.hasSuffix(".app") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private func ask() {
        let alert = NSAlert()
        alert.messageText = "Check for updates automatically?"
        alert.informativeText = "Giraffe can look for a new version once a day. It only asks GitHub for the newest version number and sends nothing about you or your projects. You can change this in the Giraffe menu."
        alert.addButton(withTitle: "Check Automatically")
        alert.addButton(withTitle: "Don’t Check")
        automatic = alert.runModal() == .alertFirstButtonReturn
    }

    private func checkIfDue() {
        guard automatic == true, !busy else { return }
        let last = defaults.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) > 23 * 3600 { Task { await check(manual: false) } }
    }

    // MARK: Checking

    private struct Release: Decodable {
        struct Asset: Decodable { var name: String; var browser_download_url: URL }
        var tag_name: String
        var body: String?
        var assets: [Asset]
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
        var download: URL? { assets.first { $0.name == "Giraffe.zip" }?.browser_download_url }
    }

    func check(manual: Bool) async {
        guard !busy else { return }
        busy = true
        var found: Release?
        do {
            var request = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("Giraffe/\(current)", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Problem.feed(http.statusCode) }
            found = try JSONDecoder().decode(Release.self, from: data)
            defaults.set(Date(), forKey: "lastUpdateCheck")
        } catch {
            busy = false
            if manual { tell("Couldn’t check for updates", (error as? Problem)?.errorDescription ?? error.localizedDescription) }
            return
        }
        busy = false
        guard let release = found, Self.newer(release.version, than: current) else {
            if manual { tell("You’re up to date", "Giraffe \(current) is the newest version.") }
            return
        }
        if !manual && defaults.string(forKey: "skippedVersion") == release.version { return }
        offer(release)
    }

    private var prompt: UpdatePrompt?
    private var installing: Task<Void, Never>?

    private func offer(_ release: Release) {
        if let prompt, prompt.isShowing { prompt.bringToFront(); return }
        let p = UpdatePrompt(version: release.version, current: current, notes: ReleaseNotes.parse(release.body ?? ""))
        p.actions = .init(
            install: { [weak self] in self?.installing = Task { [weak self] in await self?.install(release) } },
            later: { [weak self] in self?.dismiss() },
            skip: { [weak self] in self?.defaults.set(release.version, forKey: "skippedVersion"); self?.dismiss() },
            cancel: { [weak self] in self?.installing?.cancel() })
        prompt = p
        p.show()
    }

    private func dismiss() { prompt?.close(); prompt = nil }

    // MARK: Installing

    enum Problem: LocalizedError {
        case feed(Int), noDownload, download(Int), unzip, missing, notOurs, notNotarized, notNewer, translocated, cantWrite
        var errorDescription: String? {
            switch self {
            case .feed(let code): return "GitHub answered with an error (\(code)). Try again later."
            case .noDownload: return "That release has no Giraffe.zip to download."
            case .download(let code): return "The download failed (\(code)). Try again later."
            case .unzip, .missing: return "The download wasn’t a Giraffe app."
            case .notOurs: return "The download isn’t signed by Giraffe’s developer, so it wasn’t installed."
            case .notNotarized: return "Apple hasn’t approved the download, so it wasn’t installed."
            case .notNewer: return "The download isn’t newer than this copy of Giraffe."
            case .translocated: return "Move Giraffe to your Applications folder first, then check again."
            case .cantWrite: return "Giraffe can’t replace itself where it is. Download the new version from giraffe.nick.earth."
            }
        }
    }

    private func install(_ release: Release) async {
        busy = true
        defer { busy = false }
        let app = Bundle.main.bundleURL
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("giraffe-update-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            // A copy macOS opened from a random read-only place (because it was never moved) can't be replaced.
            guard !app.path.contains("/AppTranslocation/") else { throw Problem.translocated }
            // Both the folder and the app itself must be this person's to change, or the swap could fail halfway.
            let owner = (try? FileManager.default.attributesOfItem(atPath: app.path)[.ownerAccountID] as? NSNumber)?.uint32Value
            guard owner == getuid(), FileManager.default.isWritableFile(atPath: app.path),
                  FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw Problem.cantWrite }
            guard let url = release.download else { throw Problem.noDownload }
            guard url.scheme == "https" || Self.override != nil else { throw Problem.noDownload }

            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            // The window shows how far the download has got, read off the download itself ten times a second.
            prompt?.phase = .downloading(received: 0, total: 0)
            let watcher = DownloadWatcher()
            let ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let task = watcher.task, case .downloading = Updater.shared.prompt?.phase else { return }
                    Updater.shared.prompt?.phase = .downloading(received: task.countOfBytesReceived, total: task.countOfBytesExpectedToReceive)
                }
            }
            defer { ticker.invalidate() }
            let (file, response) = try await URLSession.shared.download(for: URLRequest(url: url, timeoutInterval: 120), delegate: watcher)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Problem.download(http.statusCode) }
            try Task.checkCancellation()
            let zip = work.appendingPathComponent("Giraffe.zip")
            try FileManager.default.moveItem(at: file, to: zip)
            prompt?.phase = .checking

            // Unpack, move the new copy beside the old one, and only then check it: what gets checked is exactly
            // what gets swapped in, with nothing left to change in between. Being on the same disk makes the swap a rename.
            let staged = app.deletingLastPathComponent().appendingPathComponent(".Giraffe-\(UUID().uuidString).app")
            let current = self.current
            do {
                try await Task.detached {
                    let out = work.appendingPathComponent("unzipped")
                    guard Self.safeArchive(zip), Self.launch("/usr/bin/ditto", ["-x", "-k", zip.path, out.path]) else { throw Problem.unzip }
                    // Exactly one thing inside, a real folder called Giraffe.app, not a link to somewhere else.
                    let inside = (try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []
                    let new = out.appendingPathComponent("Giraffe.app")
                    guard inside == ["Giraffe.app"],
                          let kind = try? FileManager.default.attributesOfItem(atPath: new.path)[.type] as? FileAttributeType,
                          kind == .typeDirectory else { throw Problem.missing }
                    try FileManager.default.moveItem(at: new, to: staged)
                    try Self.verify(staged, newerThan: current)
                }.value
            } catch {
                try? FileManager.default.removeItem(at: staged)
                throw error
            }
            do { _ = try FileManager.default.replaceItemAt(app, withItemAt: staged) } catch {
                try? FileManager.default.removeItem(at: staged)
                throw Problem.cantWrite
            }
            relaunch(app)
        } catch is CancellationError {
            dismiss()
        } catch let error as URLError where error.code == .cancelled {
            dismiss()
        } catch {
            let message = (error as? Problem)?.errorDescription ?? error.localizedDescription
            if let prompt, prompt.isShowing { prompt.phase = .failed(message) } else { tell("Couldn’t update Giraffe", message) }
        }
    }

    /// Hands back the download's task as soon as URLSession makes it, so its progress can be read.
    private final class DownloadWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        @MainActor var task: URLSessionTask?
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.task = task } }
        }
    }

    /// The checks every update must pass before it can replace this app.
    nonisolated static func verify(_ app: URL, newerThan current: String) throws {
        // The app itself, not a link to one somewhere else that could be swapped after this check.
        guard (try? FileManager.default.attributesOfItem(atPath: app.path)[.type] as? FileAttributeType) == .typeDirectory
        else { throw Problem.notOurs }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(Self.requirement as CFString, [], &requirement) == errSecSuccess, let requirement
        else { throw Problem.notOurs }
        let flags = SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures) | UInt32(kSecCSStrictValidate)
                               | UInt32(kSecCSCheckNestedCode) | UInt32(kSecCSRestrictSymlinks))
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw Problem.notOurs }
        // Gatekeeper's own verdict: it accepts a Developer ID app only once Apple has notarized it.
        guard launch("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path]) else { throw Problem.notNotarized }
        // Read the version from the signed bundle itself, not from the release page, so nobody can roll Giraffe back.
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = info["CFBundleShortVersionString"] as? String, newer(version, than: current)
        else { throw Problem.notNewer }
    }

    nonisolated static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Looks inside the zip before anything is unpacked: no links (Giraffe has none), and no names that could land
    /// outside the folder it's unpacked into.
    nonisolated private static func safeArchive(_ zip: URL) -> Bool {
        guard let long = output("/usr/bin/zipinfo", [zip.path]), let names = output("/usr/bin/zipinfo", ["-1", zip.path]) else { return false }
        let entries = long.split(separator: "\n").filter { $0.first.map { "-dl".contains($0) } ?? false }
        guard !entries.isEmpty, !entries.contains(where: { $0.hasPrefix("l") }) else { return false }
        return names.split(separator: "\n").allSatisfy { name in
            name.hasPrefix("Giraffe.app/") && !name.split(separator: "/").contains("..")
        }
    }

    nonisolated private static func launch(_ path: String, _ args: [String]) -> Bool { output(path, args) != nil }

    /// What a command printed, or nil if it failed.
    nonisolated private static func output(_ path: String, _ args: [String]) -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// Opens the new copy once this one has quit. The little shell waits up to a minute for this process to be gone,
    /// and gives up quietly if it's still running (someone cancelled quitting).
    private func relaunch(_ app: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "i=0; while /bin/kill -0 \(pid) 2>/dev/null && [ $i -lt 300 ]; do /bin/sleep 0.2; i=$((i+1)); done; /bin/kill -0 \(pid) 2>/dev/null || /usr/bin/open \"$0\"", app.path]
        try? process.run()
        NSApp.terminate(nil)
    }

    private func tell(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
