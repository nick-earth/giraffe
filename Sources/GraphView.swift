import AppKit
import SwiftUI

struct GraphScroll: NSViewRepresentable {
    @ObservedObject var model: ProjectModel
    var tick: Date

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let graph = GraphView()
        graph.model = model
        scroll.documentView = graph
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.canvas
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(graph, selector: #selector(GraphView.scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        // Opening a panel or dragging a divider changes the frame without scrolling anything.
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(graph, selector: #selector(GraphView.scrolled), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? GraphView)?.update()
    }
}

/// Draws the graph. Only visible rows are drawn, so long histories cost nothing extra.
final class GraphView: NSView {
    weak var model: ProjectModel?

    private let rowHeight: CGFloat = 32
    private let margin: CGFloat = 24
    private let topPad: CGFloat = 8
    private var layout_ = GraphLayout()
    private var repoID: String?
    private var selected: Int?
    private var hovered: Int?
    private var focus: ProjectModel.Focus?
    private var focusStrands = Set<Int>()
    private var matches: Set<Int>?
    private var scrollStamp = 0
    private var manyAuthors = false
    private var checkouts: [String: [Worktree]] = [:]

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    private var laneWidth: CGFloat { layout_.laneCount < 2 ? 20 : min(20, 260 / CGFloat(layout_.laneCount - 1)) }
    private var gutter: CGFloat { margin * 2 + CGFloat(layout_.laneCount - 1) * laneWidth - 4 }
    private func x(_ col: Int) -> CGFloat { margin + CGFloat(col) * laneWidth }
    private func y(_ row: Int) -> CGFloat { topPad + CGFloat(row) * rowHeight }
    private func row(at point: NSPoint) -> Int? {
        let i = Int(floor((point.y - topPad) / rowHeight))
        return layout_.rows.indices.contains(i) ? i : nil
    }

    // MARK: Taking in changes

    func update() {
        guard let model, let scroll = enclosingScrollView else { return }
        let isNew = repoID != model.repo?.id
        if isNew { scrollStamp = model.scroll?.stamp ?? scrollStamp; if model.scroll != nil { scrollStamp -= 1 } }
        if isNew || layout_ != model.layout {
            // Keep the same commit under the reader's eye when rows arrive above it.
            let offset = scroll.contentView.bounds.minY
            let anchor = !isNew && offset > rowHeight ? row(at: NSPoint(x: 0, y: offset + topPad)).map { (layout_.rows[$0].commit.id, offset - y($0)) } : nil
            layout_ = model.layout
            repoID = model.repo?.id
            hovered = nil
            manyAuthors = Set(layout_.rows.lazy.filter(\.commit.isCommit).map(\.commit.author)).count > 1
            resize()
            if isNew { scroll.contentView.scroll(to: .zero) }
            else if let anchor, let i = layout_.index[anchor.0] {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y(i) + anchor.1))
            }
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        checkouts = Dictionary(grouping: (model.repo?.worktrees ?? []).filter { $0.head != nil && !$0.missing }, by: { $0.head! })
        selected = model.selected.flatMap { layout_.index[$0.id] }
        focus = model.focused
        focusStrands = Set((focus?.rows ?? []).compactMap { layout_.rows.indices.contains($0) ? layout_.rows[$0].strand : nil })
        matches = model.matches.map(Set.init)
        if let request = model.scroll, request.stamp != scrollStamp, !layout_.rows.isEmpty {
            scrollStamp = request.stamp
            let height = scroll.contentView.bounds.height
            let seen = scroll.contentView.bounds
            if y(request.row) < seen.minY || y(request.row) + rowHeight > seen.maxY {
                let target = max(0, min(y(request.row) - height / 3, frame.height - height))
                scroll.contentView.scroll(to: NSPoint(x: 0, y: target))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        needsDisplay = true
    }

    private func resize() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let height = max(clip.bounds.height, topPad * 2 + CGFloat(layout_.rows.count) * rowHeight)
        let size = NSSize(width: clip.bounds.width, height: height)
        if frame.size != size { setFrameSize(size); needsDisplay = true }
    }

    @objc func scrolled() {
        resize()
        if layout_.truncated, visibleRect.maxY > frame.height - rowHeight * 60 { model?.loadMore() }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { super.resizeSubviews(withOldSize: oldSize); needsDisplay = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); resize() }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    // MARK: Drawing

    /// Colours settled for this pass, mixed into the canvas so overlapping lines stay flat.
    private struct Inks { var live: [NSColor]; var merged: [NSColor]; var dim: [NSColor] }

    private func inks() -> Inks {
        let base = [Theme.trunk] + Theme.palette
        func mix(_ amount: CGFloat) -> [NSColor] {
            base.map { $0.usingColorSpace(.sRGB)!.blended(withFraction: amount, of: Theme.canvas.usingColorSpace(.sRGB)!)! }
        }
        return Inks(live: mix(0), merged: mix(0.45), dim: mix(0.82))
    }

    private func ink(_ strand: Int, _ inks: Inks) -> NSColor {
        let s = layout_.strands[strand]
        if focus != nil, !focusStrands.contains(strand) { return inks.dim[s.color + 1] }
        return (s.live ? inks.live : inks.merged)[s.color + 1]
    }

    /// What's behind a row, so gaps around nodes and crossings match it when it's highlighted.
    private func backdrop(_ i: Int) -> NSColor {
        let active = window?.isKeyWindow == true && window?.firstResponder === self
        let tint: CGFloat = i == selected ? (active ? 0.12 : 0.09) : i == hovered ? 0.045 : 0
        let canvas = Theme.canvas.usingColorSpace(.sRGB)!
        return tint == 0 ? canvas : canvas.blended(withFraction: tint, of: Theme.ink.usingColorSpace(.sRGB)!)!
    }

    private func faded(_ i: Int) -> Bool {
        if let focus, !focus.rows.contains(i) { return true }
        if let matches, !matches.contains(i) { return true }
        return false
    }

    override func draw(_ dirty: NSRect) {
        Theme.canvas.setFill()
        dirty.fill()
        guard !layout_.rows.isEmpty else { return }
        let first = max(0, Int((dirty.minY - topPad) / rowHeight) - 1)
        let last = min(layout_.rows.count - 1, Int((dirty.maxY - topPad) / rowHeight) + 1)
        guard first <= last else { return }
        let inks = inks()

        for i in first...last where i == selected || i == hovered {
            backdrop(i).setFill()
            NSBezierPath(roundedRect: NSRect(x: 8, y: y(i) + 1, width: bounds.width - 16, height: rowHeight - 2), xRadius: 8, yRadius: 8).fill()
        }
        for i in first...last { drawLines(i, inks) }
        for i in first...last { drawConnectors(i, inks) }
        for i in first...last { drawText(i, inks); drawNode(i, inks) }

        if layout_.truncated, last == layout_.rows.count - 1 {
            let fade = NSRect(x: 0, y: y(last) - rowHeight, width: gutter, height: rowHeight * 2)
            NSGradient(starting: Theme.canvas.withAlphaComponent(0), ending: Theme.canvas)?.draw(in: fade, angle: 90)
        }
    }

    private func stroke(_ path: NSBezierPath, _ line: GraphLayout.Line, _ inks: Inks) {
        path.lineWidth = line.strand == GraphLayout.trunk ? 3 : 2
        path.lineCapStyle = .butt
        if line.dashed { path.setLineDash([3, 3], count: 2, phase: 0) }
        ink(line.strand, inks).setStroke()
        path.stroke()
    }

    private func drawLines(_ i: Int, _ inks: Inks) {
        let row = layout_.rows[i], top = y(i), mid = top + rowHeight / 2, bottom = top + rowHeight
        func vertical(_ line: GraphLayout.Line, _ from: CGFloat, _ to: CGFloat) {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x(line.col), y: from))
            path.line(to: NSPoint(x: x(line.col), y: to))
            stroke(path, line, inks)
        }
        for line in row.through { vertical(line, top, bottom) }
        if let line = row.top { vertical(line, top, mid) }
        if let line = row.bottom { vertical(line, mid, bottom) }
    }

    /// Branches leave and rejoin along the row of the commit that did it, with one
    /// rounded turn. A halo lifts them over any line they cross.
    private func drawConnectors(_ i: Int, _ inks: Inks) {
        let row = layout_.rows[i]
        guard !row.joins.isEmpty || !row.splits.isEmpty else { return }
        let mid = y(i) + rowHeight / 2, from = x(row.col)
        func connect(_ line: GraphLayout.Line, end: CGFloat) {
            let to = x(line.col), way: CGFloat = to > from ? 1 : -1
            let r = min(11, abs(to - from)), vertical: CGFloat = end > mid ? 1 : -1
            let path = NSBezierPath()
            path.move(to: NSPoint(x: from, y: mid))
            path.line(to: NSPoint(x: to - way * r, y: mid))
            path.curve(to: NSPoint(x: to, y: mid + vertical * r),
                       controlPoint1: NSPoint(x: to - way * r * 0.45, y: mid), controlPoint2: NSPoint(x: to, y: mid + vertical * r * 0.45))
            path.line(to: NSPoint(x: to, y: end))
            let halo = path.copy() as! NSBezierPath
            halo.lineWidth = 6
            backdrop(i).setStroke()
            halo.stroke()
            stroke(path, line, inks)
        }
        let far: (GraphLayout.Line, GraphLayout.Line) -> Bool = { abs($0.col - row.col) > abs($1.col - row.col) }
        for line in row.joins.sorted(by: far) { connect(line, end: y(i)) }
        for line in row.splits.sorted(by: far) { connect(line, end: y(i) + rowHeight) }
    }

    private func drawNode(_ i: Int, _ inks: Inks) {
        let row = layout_.rows[i], center = NSPoint(x: x(row.col), y: y(i) + rowHeight / 2)
        let color = faded(i) && matches == nil ? inks.dim[layout_.strands[row.strand].color + 1] : ink(row.strand, inks)
        func disc(_ r: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }
        func ring(_ r: CGFloat, _ width: CGFloat, dash: Bool = false) {
            let path = disc(r)
            path.lineWidth = width
            if dash { path.setLineDash([2.6, 2.2], count: 2, phase: 0) }
            color.setStroke()
            path.stroke()
        }
        switch row.commit.kind {
        case .wip:
            backdrop(i).setFill(); disc(9).fill()
            color.withAlphaComponent(0.18).setFill(); disc(8).fill()
            ring(7, 1.8, dash: true)
            color.setFill(); disc(2.6).fill()
        case .stash:
            let box = NSRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)
            backdrop(i).setFill(); box.insetBy(dx: -2, dy: -2).fill()
            let path = NSBezierPath(roundedRect: box, xRadius: 2.5, yRadius: 2.5)
            path.lineWidth = 1.8
            color.setStroke(); path.stroke()
        case .commit:
            if checkouts[row.commit.id] != nil {
                backdrop(i).setFill(); disc(9.5).fill()
                ring(7.5, 2)
                color.setFill(); disc(4.2).fill()
            } else if row.commit.isMerge {
                backdrop(i).setFill(); disc(5.5).fill()
                color.setFill(); disc(3.2).fill()
            } else {
                backdrop(i).setFill(); disc(7).fill()
                color.setFill(); disc(5).fill()
            }
        }
    }

    // MARK: Labels

    private struct Chip { var text: String; var symbols: [String]; var solid: Bool; var color: NSColor }

    private func chips(_ i: Int, _ color: NSColor) -> [Chip] {
        let row = layout_.rows[i]
        let here = checkouts[row.commit.id] ?? []
        var result: [Chip] = []
        if case .stash = row.commit.kind { return [Chip(text: "stash", symbols: ["tray.full"], solid: false, color: color)] }
        if case .wip(let path) = row.commit.kind, let tree = model?.repo?.worktrees.first(where: { $0.path == path }) {
            return [Chip(text: (tree.operation.map { $0 + " " } ?? "") + tree.label, symbols: ["pencil"], solid: true, color: color)]
        }
        let locals = row.refs.filter { $0.kind == .local }, remotes = row.refs.filter { $0.kind == .remote }
        var absorbed = Set<String>()
        for ref in locals.sorted(by: { a, b in here.contains { $0.branch == a.name } && !here.contains { $0.branch == b.name } }) {
            var symbols: [String] = []
            let out = here.contains { $0.branch == ref.name }
            if out { symbols.append("folder.fill") }
            for remote in remotes where remote.name == ref.upstream || remote.shortName == ref.name { absorbed.insert(remote.name) }
            if remotes.contains(where: { $0.name == ref.upstream || $0.shortName == ref.name }) { symbols.append("cloud.fill") }
            result.append(Chip(text: ref.name, symbols: symbols, solid: out, color: color))
        }
        for tree in here where tree.branch == nil {
            result.insert(Chip(text: tree.rebasing.map { "rebasing " + $0 } ?? "detached HEAD", symbols: ["folder.fill"], solid: true, color: color), at: 0)
        }
        for ref in remotes where !absorbed.contains(ref.name) {
            result.append(Chip(text: ref.name, symbols: ["cloud"], solid: false, color: color))
        }
        for ref in row.refs where ref.kind == .tag {
            result.append(Chip(text: ref.name, symbols: ["tag"], solid: false, color: Theme.soft))
        }
        return result
    }

    private static var symbolCache: [String: NSImage] = [:]
    private func symbol(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImage? {
        let c = color.usingColorSpace(.sRGB) ?? color
        let key = "\(name)\(size)\(c.redComponent)\(c.greenComponent)\(c.blueComponent)\(c.alphaComponent)"
        if let hit = Self.symbolCache[key] { return hit }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: [c])))
        Self.symbolCache[key] = image
        return image
    }

    private static func style(_ mode: NSLineBreakMode, _ align: NSTextAlignment = .left) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = mode
        p.alignment = align
        return p
    }
    private static let tail = style(.byTruncatingTail), middle = style(.byTruncatingMiddle), right = style(.byClipping, .right)
    private static let chipFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    private static let subjectFont = NSFont.systemFont(ofSize: 13)
    private static let wipFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let sideFont = NSFont.systemFont(ofSize: 11.5)
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)

    private func put(_ text: String, _ font: NSFont, _ color: NSColor, _ style: NSParagraphStyle, x: CGFloat, width: CGFloat, mid: CGFloat) {
        guard width > 8 else { return }
        let height = ceil(font.ascender - font.descender)
        (text as NSString).draw(with: NSRect(x: x, y: mid - height / 2, width: width, height: height),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    private func drawText(_ i: Int, _ inks: Inks) {
        let row = layout_.rows[i], commit = row.commit, mid = y(i) + rowHeight / 2
        let alpha: CGFloat = faded(i) ? 0.3 : 1
        let color = Theme.color(layout_.strands[row.strand])
        var left = gutter, right = bounds.width - 22

        put(commit.date.short, Self.timeFont, Theme.faint.withAlphaComponent(alpha), Self.right, x: right - 44, width: 44, mid: mid)
        right -= 54
        if manyAuthors, bounds.width > 620 {
            put(commit.author, Self.sideFont, Theme.faint.withAlphaComponent(alpha), Self.tail, x: right - 100, width: 100, mid: mid)
            right -= 110
        }
        if commit.byClaude, let mark = symbol("sparkle", 10, Theme.claude) {
            mark.draw(in: NSRect(x: right - 12, y: mid - mark.size.height / 2, width: mark.size.width, height: mark.size.height),
                      from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
            right -= 22
        }

        let all = chips(i, color)
        if !all.isEmpty {
            // A thin leader ties the label to its lane.
            let edge = x(([row.col] + row.joins.map(\.col) + row.splits.map(\.col)).max()!) + 11
            if left - edge > 6 {
                let leader = NSBezierPath()
                leader.move(to: NSPoint(x: edge, y: mid))
                leader.line(to: NSPoint(x: left - 3, y: mid))
                leader.lineWidth = 1
                leader.setLineDash([1.5, 3], count: 2, phase: 0)
                color.withAlphaComponent(0.55 * alpha).setStroke()
                leader.stroke()
            }
        }
        let chipEnd = left + (right - left) * 0.6
        for (n, var chip) in all.enumerated() {
            if alpha < 1 { chip.solid = false }
            let rest = all.count - n
            if n > 0, left > chipEnd - 70 || n >= 4 {
                put("+\(rest)", Self.chipFont, Theme.soft.withAlphaComponent(alpha), Self.tail, x: left + 2, width: 30, mid: mid)
                left += 32
                break
            }
            left = draw(chip, at: left, mid: mid, limit: min(230, chipEnd - left), alpha: alpha, backdrop: backdrop(i)) + 5
        }
        if !all.isEmpty { left += 4 }

        let quiet = commit.isMerge
        var isWip = false
        if case .wip = commit.kind { isWip = true }
        put(commit.subject, isWip ? Self.wipFont : Self.subjectFont,
            (isWip ? Theme.edited : quiet ? Theme.faint : commit.isCommit ? Theme.ink : Theme.soft).withAlphaComponent(alpha),
            Self.tail, x: left, width: right - left - 8, mid: mid)
    }

    private func draw(_ chip: Chip, at left: CGFloat, mid: CGFloat, limit: CGFloat, alpha: CGFloat, backdrop: NSColor) -> CGFloat {
        let color = chip.color, text = chip.solid ? Theme.canvas : color
        let images = chip.symbols.compactMap { symbol($0, 9, text) }
        let iconWidth = images.reduce(0) { $0 + $1.size.width + 4 }
        let natural = ceil((chip.text as NSString).size(withAttributes: [.font: Self.chipFont]).width) + 1
        let width = min(natural, max(24, limit - iconWidth - 14))
        let box = NSRect(x: left, y: mid - 10, width: width + iconWidth + 14, height: 20)
        let shape = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        backdrop.setFill(); shape.fill()
        color.withAlphaComponent((chip.solid ? 1 : 0.15) * alpha).setFill(); shape.fill()
        var at = left + 7
        for image in images {
            image.draw(in: NSRect(x: at, y: mid - image.size.height / 2, width: image.size.width, height: image.size.height),
                       from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
            at += image.size.width + 4
        }
        put(chip.text, Self.chipFont, text.withAlphaComponent(alpha), Self.middle, x: at, width: width + 1, mid: mid)
        return box.maxX
    }

    // MARK: Mouse and keyboard

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { hover(row(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    private func hover(_ i: Int?) {
        guard i != hovered else { return }
        for r in [hovered, i].compactMap({ $0 }) { setNeedsDisplay(NSRect(x: 0, y: y(r), width: bounds.width, height: rowHeight)) }
        hovered = i
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if let i = row(at: convert(event.locationInWindow, from: nil)) { choose(i) } else { model?.clearSelection() }
    }

    private func choose(_ i: Int) { model?.select(layout_.rows[i].commit) }

    override func keyDown(with event: NSEvent) {
        let count = layout_.rows.count
        guard count > 0 else { return super.keyDown(with: event) }
        func go(_ i: Int) {
            let i = max(0, min(count - 1, i))
            choose(i)
            scrollToVisible(NSRect(x: 0, y: y(i) - rowHeight, width: 1, height: rowHeight * 3))
        }
        let page = max(1, Int(visibleRect.height / rowHeight) - 2)
        switch event.keyCode {
        case 125: go(selected.map { $0 + 1 } ?? 0)
        case 126: go(selected.map { $0 - 1 } ?? 0)
        case 121: go((selected ?? 0) + page)
        case 116: go((selected ?? 0) - page)
        case 115: go(0)
        case 119: go(count - 1)
        case 53: model?.escape()
        default: super.keyDown(with: event)
        }
    }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let i = row(at: convert(event.locationInWindow, from: nil)) else { return nil }
        choose(i)
        let row = layout_.rows[i], menu = NSMenu()
        func item(_ title: String, _ action: @escaping () -> Void) { menu.addItem(ActionItem(title, action)) }
        if case .wip(let path) = row.commit.kind {
            item("Show in Finder") { Opener.reveal(path) }
            for app in Opener.apps { item("Open in \(app.name)") { Opener.open(path, in: app) } }
            menu.addItem(.separator())
            item("Copy Folder Path") { Opener.copy(path) }
            return menu
        }
        for ref in row.refs where ref.kind != .tag {
            item("Focus on \(ref.name)") { [weak model] in model?.focus(ref) }
        }
        for ref in row.refs { item("Copy “\(ref.name)”") { Opener.copy(ref.name) } }
        if !row.refs.isEmpty { menu.addItem(.separator()) }
        item("Copy Commit Hash") { Opener.copy(row.commit.id) }
        item("Copy Message") { Opener.copy(row.commit.subject) }
        return menu
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { "Commit graph" }
    override func accessibilityChildren() -> [Any]? {
        guard !layout_.rows.isEmpty else { return [] }
        let first = max(0, Int((visibleRect.minY - topPad) / rowHeight)), last = min(layout_.rows.count - 1, Int(visibleRect.maxY / rowHeight))
        guard first <= last else { return [] }
        return (first...last).map { i in
            let row = layout_.rows[i], names = chips(i, Theme.ink).map(\.text).joined(separator: ", ")
            let element = RowElement()
            element.setAccessibilityRole(.button)
            element.setAccessibilityParent(self)
            element.setAccessibilityLabel([names, row.commit.subject, row.commit.author, row.commit.date.ago].filter { !$0.isEmpty }.joined(separator: ", "))
            element.setAccessibilityFrame(NSAccessibility.screenRect(fromView: self, rect: NSRect(x: 0, y: y(i), width: bounds.width, height: rowHeight)))
            element.press = { [weak self] in self?.choose(i) }
            return element
        }
    }
}

private final class RowElement: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
