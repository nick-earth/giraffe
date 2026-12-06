import AppKit
import SwiftUI

struct DiffPane: View {
    @ObservedObject var model: ProjectModel
    var file: FileChange
    @AppStorage("syntax") private var colourCode = true
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(file.oldPath.map { "\($0)  →  \(file.path)" } ?? file.path)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                Spacer()
                Button { model.closeFile() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22) }
                    .buttonStyle(.plain).foregroundStyle(Color.soft).help("Close").accessibilityLabel("Close diff")
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            Divider().overlay(Color.hairline)
            if let diff = model.diff { DiffText(diff: diff, path: file.path, colour: colourCode) } else { Color.canvas }
        }
        .background(Color.raised)
    }
}

struct DiffText: NSViewRepresentable {
    var diff: Diff
    var path: String
    var colour: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage(), manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.allowsNonContiguousLayout = true
        let view = DiffTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.isHorizontallyResizable = true
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.textContainerInset = NSSize(width: DiffTextView.gutter, height: 8)
        view.drawsBackground = true
        view.backgroundColor = Theme.canvas
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = Theme.canvas
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? DiffTextView, view.diff != diff || view.path != path || view.colour != colour else { return }
        let isRefresh = view.diff.lines.first?.text == diff.lines.first?.text && !view.diff.lines.isEmpty && view.path == path
        view.diff = diff
        view.path = path
        view.colour = colour
        // Untrusted projects can hold anything, so very big diffs stay plain rather than risk a slow redraw.
        let language = !colour ? nil : Syntax.language(for: path).flatMap { lang in
            diff.lines.reduce(0) { $0 + $1.text.utf16.count } <= Syntax.maxText ? lang : nil
        }
        // The old and new sides each carry their own open comment or string from line to line.
        var before = Syntax.State(), after = Syntax.State()
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = DiffTextView.lineHeight
        style.maximumLineHeight = DiffTextView.lineHeight
        style.defaultTabInterval = 28
        style.tabStops = []
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), plain = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let text = NSMutableAttributedString()
        for (index, line) in diff.lines.enumerated() {
            let side = line.kind == .hunk || line.kind == .note
            // Very long lines (minified files) would stall layout.
            let shown = line.text.count > 2000 ? String(line.text.prefix(2000)) + " …" : line.text
            let clean = shown.components(separatedBy: CharacterSet.newlines.union(CharacterSet(charactersIn: "\u{0B}\u{0C}"))).joined(separator: " ")
            let start = text.length
            text.append(NSAttributedString(string: clean + "\n", attributes: [
                .font: side ? plain : mono, .foregroundColor: side ? Theme.soft : Theme.ink, .paragraphStyle: style, .baselineOffset: side ? 2 : 2.5,
            ]))
            guard let language else { continue }
            switch line.kind {
            case .hunk:
                let ahead = diff.lines[(index + 1)...].prefix(400).prefix { $0.kind != .hunk }
                before = Syntax.start(ahead.filter { $0.kind != .added }.map(\.text), language)
                after = Syntax.start(ahead.filter { $0.kind != .removed }.map(\.text), language)
                continue
            case .note: continue
            default: break
            }
            let units = Array(clean.utf16)
            guard shown == line.text, units.count <= Syntax.maxLine else { continue }   // minified or cut short: plain
            var state = line.kind == .removed ? before : after
            for span in Syntax.spans(units, language, &state) {
                text.addAttribute(.foregroundColor, value: Theme.syntax(span.kind), range: NSRange(location: start + span.start, length: span.length))
            }
            switch line.kind {
            case .removed: before = state
            case .added: after = state
            default: before = state; after = state
            }
        }
        view.textStorage?.setAttributedString(text)
        if !isRefresh { view.scroll(.zero) }
        view.needsDisplay = true
    }
}

/// Paints full-width bands and line numbers behind ordinary selectable text.
final class DiffTextView: NSTextView {
    static let gutter: CGFloat = 92, lineHeight: CGFloat = 18
    var diff = Diff(lines: [])
    var path = ""
    var colour = true

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        let top = textContainerInset.height, font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        let first = max(0, Int((rect.minY - top) / Self.lineHeight)), last = min(diff.lines.count - 1, Int((rect.maxY - top) / Self.lineHeight))
        guard first <= last else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        for i in first...last {
            let line = diff.lines[i], box = NSRect(x: 0, y: top + CGFloat(i) * Self.lineHeight, width: bounds.width, height: Self.lineHeight)
            switch line.kind {
            case .added: Theme.added.withAlphaComponent(0.13).setFill(); box.fill(using: .sourceOver)
            case .removed: Theme.removed.withAlphaComponent(0.13).setFill(); box.fill(using: .sourceOver)
            case .hunk: Theme.ink.withAlphaComponent(0.05).setFill(); box.fill(using: .sourceOver)
            default: break
            }
            func number(_ n: Int?, _ x: CGFloat) {
                guard let n else { return }
                ("\(n)" as NSString).draw(in: NSRect(x: x, y: box.minY + 2, width: 34, height: 14),
                                          withAttributes: [.font: font, .foregroundColor: Theme.faint, .paragraphStyle: style])
            }
            number(line.old, 2)
            number(line.new, 38)
            let sign = line.kind == .added ? "+" : line.kind == .removed ? "−" : ""
            (sign as NSString).draw(at: NSPoint(x: 79, y: box.minY + 1), withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: line.kind == .added ? Theme.added : Theme.removed])
        }
    }
}
