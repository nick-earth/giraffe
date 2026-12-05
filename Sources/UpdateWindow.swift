import AppKit
import SwiftUI

/// The small window that offers an update and then shows it downloading and installing. One row says what's on offer,
/// a short list says what's new (taken from the GitHub release's notes), and one row holds the choices.
@MainActor
final class UpdatePrompt: ObservableObject {
    enum Phase: Equatable {
        case offer
        case downloading(received: Int64, total: Int64)
        case checking            // unpacking and checking the signature, then swapping the app
        case failed(String)
    }
    struct Actions { var install: () -> Void; var later: () -> Void; var skip: () -> Void; var cancel: () -> Void }

    let version: String, current: String, notes: [ReleaseNotes.Section]
    @Published var phase = Phase.offer
    var actions = Actions(install: {}, later: {}, skip: {}, cancel: {})
    private var window: NSWindow?

    init(version: String, current: String, notes: [ReleaseNotes.Section]) {
        self.version = version; self.current = current; self.notes = notes
    }

    func show() {
        let host = NSHostingView(rootView: UpdateView(prompt: self))
        host.safeAreaRegions = []     // the content starts at the top; there's no title bar to leave room for
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Software Update"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        // No window buttons: Later and Cancel (and Esc) close it, and without them the window can start right at the top.
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        w.contentView = host
        w.delegate = closer
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    var isShowing: Bool { window?.isVisible == true }
    func bringToFront() { NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil) }
    func close() { window?.delegate = nil; window?.close(); window = nil }

    /// Closing the window with its red button means "later", or "cancel" while it's downloading.
    private lazy var closer = Closer { [weak self] in
        guard let self else { return }
        window = nil      // it's already closing
        switch phase {
        case .downloading: actions.cancel()
        case .checking: break
        default: actions.later()
        }
    }
    private final class Closer: NSObject, NSWindowDelegate {
        let closed: () -> Void
        init(_ closed: @escaping () -> Void) { self.closed = closed }
        func windowWillClose(_ notification: Notification) { closed() }
    }
}

private let amber = Color(red: 0xD9 / 255, green: 0x8A / 255, blue: 0x08 / 255)

private struct UpdateView: View {
    @ObservedObject var prompt: UpdatePrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.headline)
                    Text("You have \(prompt.current).").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if !prompt.notes.isEmpty { notes }
            footer
        }
        .padding(16)
        .frame(width: 380)
    }

    private var title: String {
        switch prompt.phase {
        case .offer: return "Giraffe \(prompt.version) is available"
        case .failed: return "Couldn’t update Giraffe"
        default: return "Updating Giraffe to \(prompt.version)"
        }
    }

    private var notes: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(prompt.notes.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(section.title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).tracking(0.5)
                        ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                if line.bullet {
                                    Circle().fill(amber).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                                }
                                Text(line.text).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 170).fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    @ViewBuilder private var footer: some View {
        switch prompt.phase {
        case .offer:
            HStack(spacing: 8) {
                Button("Skip This Version") { prompt.actions.skip() }.buttonStyle(.link).foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Later") { prompt.actions.later() }.keyboardShortcut(.cancelAction)
                Button("Install and Relaunch") { prompt.actions.install() }
                    .buttonStyle(.borderedProminent).tint(amber).keyboardShortcut(.defaultAction)
            }
        case .downloading(let received, let total):
            progress(total > 0 ? Double(received) / Double(total) : nil,
                     total > 0 ? "Downloading… \(mb(received)) of \(mb(total))" : "Downloading…", cancel: true)
        case .checking:
            progress(nil, "Checking it’s from Giraffe’s developer…", cancel: false)
        case .failed(let message):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("OK") { prompt.actions.later() }.buttonStyle(.borderedProminent).tint(amber).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func progress(_ value: Double?, _ label: String, cancel: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: value).tint(amber)
                Text(label).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Button("Cancel") { prompt.actions.cancel() }.keyboardShortcut(.cancelAction).disabled(!cancel)
        }
    }

    private func mb(_ bytes: Int64) -> String { String(format: "%.1f MB", Double(bytes) / 1_000_000) }
}

/// Release notes as people should read them. GitHub's generated notes are written for developers ("by @someone in
/// <link>", a changelog link, a list of new contributors), and each release also carries a section with checksums for
/// people verifying downloads by hand. Those are left out; headings, bullets and plain lines are kept.
enum ReleaseNotes {
    struct Line { var text: AttributedString; var bullet: Bool }
    struct Section { var title: String; var lines: [Line] }

    static func parse(_ body: String) -> [Section] {
        var sections: [Section] = [], current = Section(title: "What’s new", lines: []), skipping = false
        func flush() { if !skipping && !current.lines.isEmpty { sections.append(current) } }
        for raw in body.replacingOccurrences(of: "\r", with: "").split(separator: "\n").map(String.init) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                flush()
                let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                skipping = ["Check your download", "New Contributors"].contains { title.hasPrefix($0) }
                current = Section(title: ["What's Changed", "What’s Changed"].contains(title) ? "What’s new" : title, lines: [])
            } else if skipping || line.isEmpty || line.hasPrefix("**Full Changelog**") || line.hasPrefix("```") {
                continue
            } else if let marker = ["* ", "- ", "+ "].first(where: line.hasPrefix) {
                var text = String(line.dropFirst(marker.count))
                if let credit = text.range(of: #" by @[\w.-]+ in https?://\S+$"#, options: .regularExpression) { text.removeSubrange(credit) }
                current.lines.append(Line(text: inline(text), bullet: true))
            } else {
                current.lines.append(Line(text: inline(line), bullet: false))
            }
        }
        flush()
        return sections
    }

    /// Bold, italics and code from the Markdown, with links shown as their words only (nothing in the window opens
    /// a web page).
    private static func inline(_ text: String) -> AttributedString {
        var s = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in s.runs where run.link != nil { s[run.range].link = nil }
        return s
    }
}
