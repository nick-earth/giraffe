// Only compiled by ./build.sh snapshot. Walks the app through its screens and saves pictures.
import AppKit
import SwiftUI
import ScreenCaptureKit
import AVFoundation

enum Snapshot {
    @MainActor static func start(_ store: Store) {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["GIRAFFE_OUT"], let root = env["GIRAFFE_ROOT"] else { return }
        let prefix = env["GIRAFFE_PREFIX"] ?? ""
        let pick = env["GIRAFFE_PICK"]
        Task { @MainActor in
            NSApp.appearance = NSAppearance(named: env["GIRAFFE_DARK"] == "1" ? .darkAqua : .aqua)
            let window = NSApp.windows.first { $0.contentView != nil }!
            window.setContentSize(NSSize(width: 1360, height: 860))
            // The sidebar is see-through, so whatever is behind the window shows in the pictures. Put a plain backdrop
            // behind it, the grey of an empty desktop, so the pictures look the same on any Mac.
            let dark = env["GIRAFFE_DARK"] == "1", screen = (window.screen ?? NSScreen.main!).frame
            let back = NSWindow(contentRect: screen, styleMask: .borderless, backing: .buffered, defer: false)
            // GIRAFFE_BACKDROP=141311 matches a web page's background, so the window's rounded corners blend into it
            let hex = env["GIRAFFE_BACKDROP"].flatMap { UInt32($0, radix: 16) }
            back.backgroundColor = hex.map { NSColor(srgbRed: CGFloat($0 >> 16 & 255) / 255, green: CGFloat($0 >> 8 & 255) / 255, blue: CGFloat($0 & 255) / 255, alpha: 1) }
                ?? NSColor(white: dark ? 0.16 : 0.9, alpha: 1)
            back.isOpaque = true; back.ignoresMouseEvents = true
            back.isReleasedWhenClosed = false; back.order(.below, relativeTo: window.windowNumber)
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            @MainActor func shot(_ name: String) async { await wait(0.9); print(name, "scrolled to", graph(window.contentView!)?.enclosingScrollView?.contentView.bounds.debugDescription ?? "-"); save(window, "\(out)/\(prefix)\(name).png") }
            for old in store.roots { store.remove(root: old) }
            await shot("0-welcome")
            let t = Date()
            store.add([URL(fileURLWithPath: root)])
            while store.scanning || store.repos.isEmpty { await wait(0.02) }
            print("scan of \(store.repos.count) projects: \(Int(-t.timeIntervalSinceNow * 1000))ms")
            await wait(0.5); await shot("1-overview")
            guard let repo = store.repos.first(where: { pick == nil || $0.name == pick }) else { print("no \(pick ?? "project")"); exit(1) }
            store.selection = repo.id
            await wait(0.6); await shot("2-project")
            if let dir = env["GIRAFFE_VIDEO"] { await film(store, window, back, dir); exit(0) }
            if let script = env["GIRAFFE_NEWS"] {   // a coworker pushes, then the app really fetches
                @MainActor func report(_ what: String) { print(what + ":", store.arrivals.map { (($0.key as NSString).deletingLastPathComponent as NSString).lastPathComponent + " = " + $0.value.text }.sorted()) }
                @MainActor func step(_ name: String) async { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = [script, name]
                    try! p.run(); while p.isRunning { await wait(0.1) }; await wait(1.5) }
                report("at launch")
                await step("my-push"); report("after my own push")
                await step("coworker"); report("pushed, not fetched")
                store.fetchAll(); await wait(3); report("fetched"); await shot("2g-news")
                await wait(5); await shot("2h-settled")
                store.markSeen(repo.id); await wait(1); report("after a minute"); await shot("2h-seen")
                store.selection = Store.overview; await shot("2i-overview")
                store.selection = store.arrivals.keys.first; await wait(0.8); report("other project open"); await shot("2j-other")
                store.selection = Store.overview; await wait(0.5); report("after leaving it")
                exit(0)
            }
            if env["GIRAFFE_GROUPS"] == "1" {   // the sidebar arranged by group
                let g = store.groups; g.saved = ProjectGroups(); g.shown = true; await shot("2k-no-groups")
                for (name, colour, symbol, inside) in [("Herd", 1, "leaf.fill", ["herd-web", "herd-api", "adoptions"]), ("Side projects", 6, "gamecontroller.fill", ["neck-and-neck", "feeder-cam"]), ("Someday", 4, "folder.fill", [])] {
                    let group = ProjectGroup(name: name, colour: colour, symbol: symbol); g.saved.save(group)
                    for repo in store.repos where inside.contains(repo.name) { g.saved.assign(repo.id, to: group.id) }
                }
                await shot("2l-groups")
                store.filter = "her"; await shot("2m-groups-filtered"); store.filter = ""
                g.saved.collapsed = [g.saved.groups[1].id]; await shot("2n-groups-collapsed")
                g.new(); await shot("2o-new-group"); if let sheet = window.attachedSheet { save(sheet, "\(out)/\(prefix)2p-editor.png") }
                g.editing = nil; g.saved = ProjectGroups(); g.shown = false
                exit(0)
            }
            if env["GIRAFFE_FETCH"] == "1" {   // pretend fetches at different stages
                let ids = store.repos.map(\.id)
                for id in ids { store.fetches.add(id) }
                store.fetches.update(repo.id, .downloading(62))
                for id in ids where id != repo.id { store.fetches.update(id, .connecting) }
                await shot("2d-fetching")
                store.fetches.update(repo.id, .connecting); await shot("2e-connecting")
                for id in ids { store.fetches.finish(id) }
                for row in store.project.layout.rows.filter({ $0.commit.isCommit }) { store.project.select(row.commit); await wait(0.5)
                    print(row.commit.subject, store.project.signature.map { "\($0.kind) \($0.verdict)" } ?? "not looked up"); await shot("2f-\(row.commit.subject)") }
                exit(0)
            }
            if env["GIRAFFE_RESIZE"] == "1" {   // the graph must always be exactly as wide as the space it has
                @MainActor func widths(_ what: String) { let g = graph(window.contentView!)!, c = g.enclosingScrollView!.contentView
                    print("\(what): graph \(Int(g.frame.width)), space \(Int(c.bounds.width))", abs(g.frame.width - c.bounds.width) < 1 ? "ok" : "WRONG") }
                @MainActor func splits(_ v: NSView) -> [NSSplitView] { ((v as? NSSplitView).map { [$0] } ?? []) + v.subviews.flatMap { splits($0) } }
                widths("start"); store.project.panelShown.toggle(); await wait(1); widths("panel toggled"); await shot("2b-toggled")
                store.project.panelShown.toggle(); await wait(1); widths("panel back")
                for split in splits(window.contentView!) where split.isVertical && split.arrangedSubviews.count > 1 {
                    let n = split.arrangedSubviews.count - 2, at = split.arrangedSubviews[n].frame.maxX
                    split.setPosition(at - 90, ofDividerAt: n); await wait(0.5); widths("divider \(n) of \(n + 2) moved from \(Int(at)) to \(Int(split.arrangedSubviews[n].frame.maxX))")
                }
                await shot("2c-dragged")
                window.setContentSize(NSSize(width: 1180, height: 800)); await wait(0.6); widths("window narrower")
                window.setContentSize(NSSize(width: 1360, height: 860)); await wait(0.6); widths("window wider")
                exit(0)
            }
            if let tree = repo.worktrees.first(where: { $0.isDirty }) {
                store.project.reveal(tree); await wait(0.6)
                if let f = store.project.files?.first { store.project.open(f) }
                await shot("3-wip-diff")
                if env["GIRAFFE_DIFFS"] == "1" {   // every changed file's diff, to check the code colouring
                    for f in store.project.files ?? [] { store.project.open(f); await shot("3-diff-" + (f.path as NSString).lastPathComponent) }
                    exit(0)
                }
                store.project.clearSelection()
            }
            if let ref = repo.unmerged.first { store.project.focus(ref); await shot("4-focus"); store.project.unfocus() }
            if let i = store.project.layout.rows.firstIndex(where: { $0.commit.isMerge }) ?? store.project.layout.rows.indices.last {
                store.project.select(store.project.layout.rows[i].commit); await wait(0.5); await shot("5-commit"); store.project.clearSelection()
            }
            store.project.query = env["GIRAFFE_QUERY"] ?? "checkout"; await shot("6-search"); store.project.query = ""
            store.quickOpen = true; store.quickQuery = env["GIRAFFE_JUMP"] ?? "ch"; await shot("7-quick"); store.quickOpen = false
            if let name = env["GIRAFFE_LIVE"] {   // edit a file behind the app's back and see that it notices
                let before = store.repos.first { $0.id == repo.id }!.dirtyCount
                try? "x".write(toFile: repo.path + "/" + name, atomically: true, encoding: .utf8)
                let s = Date()
                while store.repos.first(where: { $0.id == repo.id })!.dirtyCount == before, -s.timeIntervalSinceNow < 10 { await wait(0.05) }
                print("live update: \(before) -> \(store.repos.first { $0.id == repo.id }!.dirtyCount) after \(Int(-s.timeIntervalSinceNow * 1000))ms")
            }
            if let huge = store.repos.first(where: { $0.name == "huge" }) {
                let s = Date(); store.selection = huge.id
                while store.project.layout.rows.count < 1000 { await wait(0.01) }
                print("huge opened in \(Int(-s.timeIntervalSinceNow * 1000))ms")
                await shot("8-huge")
            }
            exit(0)
        }
    }

    /// The window and what's right under it (the plain backdrop), so its rounded corners come out solid.
    @MainActor static func grab(_ window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let top = NSScreen.screens[0].frame.maxY, r = window.frame
        let rect = CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
        // 4 | 8: windows below this one, and this one; 8: full resolution
        let image = unsafeBitCast(f, to: Capture.self)(rect, 4 | 8, UInt32(window.windowNumber), 8)?.takeRetainedValue()
        return image.flatMap { $0.width > 100 ? $0 : nil }
    }

    /// A short film of the main features, recorded at 60 frames a second with ScreenCaptureKit: just this window and
    /// the plain backdrop under it, cropped to the window, so nothing else on screen gets in. Writes film.mov in dir.
    @MainActor static func film(_ store: Store, _ window: NSWindow, _ back: NSWindow, _ dir: String) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let camera: Camera
        do { camera = try await Camera(window, back, URL(fileURLWithPath: dir + "/film.mov")) }
        catch { print("can't film: \(error)"); return }
        let start = Date()
        // when each part starts, for the web page's checkpoints
        func mark(_ name: String) { print(String(format: "chapter %.2f %@", -start.timeIntervalSinceNow, name)) }
        let p = store.project, env = ProcessInfo.processInfo.environment
        guard let repo = store.repos.first(where: { $0.id == store.selection }) else { return }
        mark("Every branch at a glance"); await wait(2.4)                                                            // the whole graph
        if let subject = env["GIRAFFE_SIGNED"], let row = p.layout.rows.first(where: { $0.commit.subject == subject }) { // a verified commit
            mark("Verified signatures"); p.select(row.commit); await wait(2.8); p.clearSelection(); await wait(0.4)
        }
        if let scroll = graph(window.contentView!)?.enclosingScrollView {                                              // down the history and back
            mark("Scroll the history"); let clip = scroll.contentView, far = min(900, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            for (a, b) in [(0.0, far), (far, 0.0)] where far > 0 {
                for i in 0...90 { let t = Double(i) / 90, e = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2   // 1.5 s, a step per frame
                    clip.scroll(to: NSPoint(x: 0, y: a + (b - a) * e)); scroll.reflectScrolledClipView(clip); await wait(1.0 / 60) }
                await wait(0.5)
            }
        }
        if let ref = repo.locals.first(where: { $0.name == env["GIRAFFE_FOCUS"] }) ?? repo.unmerged.first {          // one branch on its own
            mark("Focus on one branch"); p.focus(ref); await wait(2.8); p.unfocus(); await wait(0.5)
        }
        if let tree = repo.worktrees.first(where: { $0.isDirty && !$0.isMain }) ?? repo.worktrees.first(where: \.isDirty) { // uncommitted changes
            mark("Uncommitted changes"); p.reveal(tree); await wait(0.8)
            if let f = p.files?.first(where: { $0.path == env["GIRAFFE_DIFF"] }) ?? p.files?.first { p.open(f) }
            await wait(3.2); p.clearSelection(); await wait(0.5)
        }
        if let script = env["GIRAFFE_PUSH"] {                                                                         // a teammate pushes; fetch brings it in
            let push = Process(); push.executableURL = URL(fileURLWithPath: "/bin/bash"); push.arguments = [script]
            try? push.run(); while push.isRunning { await wait(0.05) }
            mark("Fetch what\u{2019}s new"); Task { await store.fetch(repo.id) }
            let asked = Date(); while store.arrivals[repo.id] == nil, -asked.timeIntervalSinceNow < 8 { await wait(0.05) }
            await wait(5)
        }
        mark("What needs you"); store.selection = Store.overview; await wait(3)                                    // every project at once
        let frames = await camera.stop()
        print("filmed \(frames) frames in \(Int(-start.timeIntervalSinceNow))s")
    }

    @MainActor static func graph(_ v: NSView) -> GraphView? { (v as? GraphView) ?? v.subviews.lazy.compactMap { graph($0) }.first }

    @MainActor static func save(_ window: NSWindow, _ path: String) {
        var rep: NSBitmapImageRep?
        if let image = grab(window) {
            rep = NSBitmapImageRep(cgImage: image)
        } else if let view = window.contentView?.superview, let r = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            print("window capture unavailable, drawing the view instead")
            view.cacheDisplay(in: view.bounds, to: r); rep = r
        }
        try? rep?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

/// Records two of this app's own windows (the app and the backdrop under it) into a movie as fast as the screen
/// draws, up to 60 frames a second. Frames only come when something changes; the movie keeps their real times.
final class Camera: NSObject, SCStreamOutput, @unchecked Sendable {
    private let stream: SCStream, writer: AVAssetWriter, input: AVAssetWriterInput
    private let queue = DispatchQueue(label: "camera")
    private var started = false, count = 0

    @MainActor init(_ window: NSWindow, _ back: NSWindow, _ url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ids = [window.windowNumber, back.windowNumber].map(CGWindowID.init)
        let mine = content.windows.filter { ids.contains($0.windowID) }
        let screen = window.screen ?? NSScreen.main!
        guard mine.count == 2, let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: screen.frame.midX, y: NSScreen.screens[0].frame.maxY - screen.frame.midY)) }) ?? content.displays.first
        else { throw NSError(domain: "Camera", code: 1, userInfo: [NSLocalizedDescriptionKey: "windows not found"]) }
        let scale = screen.backingScaleFactor, r = window.frame, s = screen.frame
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: r.minX - s.minX, y: s.maxY - r.maxY, width: r.width, height: r.height)
        config.width = Int(r.width * scale); config.height = Int(r.height * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.showsCursor = false; config.queueDepth = 8; config.pixelFormat = kCVPixelFormatType_32BGRA
        stream = SCStream(filter: SCContentFilter(display: display, including: mine), configuration: config, delegate: nil)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.proRes422,
                                                                      AVVideoWidthKey: config.width, AVVideoHeightKey: config.height])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        super.init()
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              (info[.status] as? Int).flatMap(SCFrameStatus.init) == .complete else { return }
        if !started { writer.startWriting(); writer.startSession(atSourceTime: buffer.presentationTimeStamp); started = true }
        if input.isReadyForMoreMediaData, input.append(buffer) { count += 1 }
    }

    func stop() async -> Int {
        try? await stream.stopCapture()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { self.input.markAsFinished(); self.writer.finishWriting { done.resume() } }
        }
        return count
    }
}
