import SwiftUI

/// The branch name with its colour. A "claude/" style prefix steps back so the useful part reads first.
struct BranchName: View {
    var name: String
    var size: CGFloat = 13
    var weight: Font.Weight = .medium
    var body: some View {
        let cut = name.lastIndex(of: "/").map { name.index(after: $0) } ?? name.startIndex
        (Text(name[..<cut]).foregroundColor(.faint) + Text(name[cut...]).foregroundColor(.ink))
            .font(.system(size: size, weight: weight))
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// The same marks the graph uses: a ringed dot for a checkout, a dashed one for uncommitted work.
struct NodeMark: View {
    var color: NSColor
    var dirty = false
    var checkedOut = false
    var body: some View {
        ZStack {
            if dirty {
                Circle().fill(Color(nsColor: color).opacity(0.18))
                Circle().strokeBorder(Color(nsColor: color), style: StrokeStyle(lineWidth: 1.6, dash: [2.4, 2]))
                Circle().fill(Color(nsColor: color)).frame(width: 4.5, height: 4.5)
            } else if checkedOut {
                Circle().strokeBorder(Color(nsColor: color), lineWidth: 1.8)
                Circle().fill(Color(nsColor: color)).frame(width: 6, height: 6)
            } else {
                Circle().fill(Color(nsColor: color)).frame(width: 9, height: 9)
            }
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

struct ClaudeBadge: View {
    var seen: Date
    var compact = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkle").font(.system(size: 9, weight: .bold))
            if !compact { Text(seen.isLive ? "Claude is working" : "Claude \(seen.ago)") }
        }
        .font(.system(size: 11, weight: seen.isLive ? .semibold : .regular))
        .foregroundStyle(seen.isLive ? Color.claude : .soft)
        .lineLimit(1)
        .fixedSize()
        .help(seen.isLive ? "A Claude Code session was active here in the last few minutes" : "Claude Code was last active here \(seen.ago)")
        .accessibilityLabel(seen.isLive ? "Claude is working here" : "Claude was here \(seen.ago)")
    }
}

struct EditedCount: View {
    var count: Int
    var body: some View {
        Label("\(count)", systemImage: "pencil")
            .labelStyle(TightLabel())
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(Color.edited)
            .help(plural(count, "uncommitted change"))
            .accessibilityLabel(plural(count, "uncommitted change"))
    }
}

struct PullCount: View {
    var count: Int
    var body: some View {
        Label("\(count)", systemImage: "arrow.down").labelStyle(TightLabel())
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(Color.added)
            .help("\(plural(count, "commit")) to pull")
            .accessibilityLabel("\(plural(count, "commit")) to pull")
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.imageScale(.small); configuration.title }
    }
}

/// A row or card that answers to the pointer.
struct QuietButton: ButtonStyle {
    final class Hover: ObservableObject { @Published var on = false }
    struct Surface: View {
        @StateObject private var hover = Hover()
        var configuration: Configuration
        var selected: Bool
        var fill: Color?
        var body: some View {
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(fill ?? .clear)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.ink.opacity(selected ? 0.10 : configuration.isPressed ? 0.09 : hover.on ? 0.05 : 0)))
                        .overlay { if fill != nil { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hairline) } }
                }
                .contentShape(Rectangle())
                .onHover { hover.on = $0 }
        }
    }
    var selected = false
    var fill: Color?
    func makeBody(configuration: Configuration) -> some View { Surface(configuration: configuration, selected: selected, fill: fill) }
}

/// The project's recent history on its side: oldest left, newest right, trunk along the bottom.
/// Short histories sit next to the project's name; long ones show their newest end.
struct MiniGraph: View {
    var layout: GraphLayout
    static let step: CGFloat = 13, lane: CGFloat = 9, maxLanes = 6

    static func height(_ layout: GraphLayout) -> CGFloat { CGFloat(min(layout.laneCount, maxLanes) - 1) * lane + 18 }

    var body: some View {
        Canvas { context, size in
            let rows = layout.rows
            guard !rows.isEmpty else { return }
            if CGFloat(rows.count) * Self.step > size.width || layout.truncated {
                context.clipToLayer { $0.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [.clear, .black]), startPoint: .zero, endPoint: CGPoint(x: 70, y: 0))) }
            }
            let end = min(size.width, CGFloat(rows.count - 1) * Self.step + 20)
            func x(_ i: Int) -> CGFloat { end - 10 - CGFloat(i) * Self.step }
            func y(_ col: Int) -> CGFloat { size.height - 9 - CGFloat(min(col, Self.maxLanes - 1)) * Self.lane }
            func color(_ strand: Int) -> Color {
                let s = layout.strands[strand]
                return Color(nsColor: Theme.color(s)).opacity(s.live ? 1 : 0.5)
            }
            func draw(_ path: Path, _ line: GraphLayout.Line) {
                context.stroke(path, with: .color(color(line.strand)),
                               style: StrokeStyle(lineWidth: line.strand == 0 ? 2.2 : 1.6, lineCap: .round, dash: line.dashed ? [2, 2.5] : []))
            }
            let half = Self.step / 2
            for (i, row) in rows.enumerated() where x(i) > -Self.step {
                let cx = x(i), cy = y(row.col)
                func flat(_ line: GraphLayout.Line, _ a: CGFloat, _ b: CGFloat) {
                    draw(Path { $0.move(to: CGPoint(x: a, y: y(line.col))); $0.addLine(to: CGPoint(x: b, y: y(line.col))) }, line)
                }
                for line in row.through { flat(line, cx + half, cx - half) }
                if let line = row.top { flat(line, cx + half, cx) }
                if let line = row.bottom { flat(line, cx, cx - half) }
                func curve(_ line: GraphLayout.Line, _ end: CGFloat) {
                    let ly = y(line.col)
                    draw(Path {
                        $0.move(to: CGPoint(x: cx, y: cy))
                        $0.addCurve(to: CGPoint(x: end, y: ly), control1: CGPoint(x: cx, y: ly), control2: CGPoint(x: cx, y: ly))
                    }, line)
                }
                for line in row.joins { curve(line, cx + half) }
                for line in row.splits { curve(line, cx - half) }
            }
            for (i, row) in rows.enumerated() where x(i) > -Self.step {
                let center = CGPoint(x: x(i), y: y(row.col)), ink = color(row.strand)
                func disc(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)) }
                if case .wip = row.commit.kind {
                    context.fill(disc(4.6), with: .color(.canvas))
                    context.stroke(disc(4), with: .color(ink), style: StrokeStyle(lineWidth: 1.3, dash: [1.8, 1.5]))
                    context.fill(disc(1.5), with: .color(ink))
                } else {
                    context.fill(disc(row.commit.isMerge ? 2 : 3.1), with: .color(ink))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct OpenMenuItems: View {
    var path: String
    var body: some View {
        Button("Show in Finder") { Opener.reveal(path) }
        ForEach(Opener.apps) { app in Button("Open in \(app.name)") { Opener.open(path, in: app) } }
        Divider()
        Button("Copy Folder Path") { Opener.copy(path) }
    }
}

/// A small ring that fills as a project downloads, or turns while the server gets ready.
struct FetchRing: View {
    var progress: Fetcher.Progress
    var body: some View {
        Group {
            if let fraction = progress.fraction {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.15), lineWidth: 2)
                    Circle().trim(from: 0, to: max(0.04, fraction)).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                .padding(1)
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .frame(width: 12, height: 12)
        .help(progress.text.prefix(1).uppercased() + progress.text.dropFirst())
        .accessibilityLabel(progress.text)
    }
}

/// A thin line across the top of a project while it fetches. Always takes its 2 points, so nothing jumps.
struct FetchLine: View {
    @ObservedObject var fetches: FetchActivity
    var id: String
    var body: some View {
        GeometryReader { space in
            if let now = fetches.progress[id] {
                if let fraction = now.fraction {
                    Rectangle().fill(Color.accentColor).frame(width: space.size.width * max(0.02, fraction)).animation(.easeOut(duration: 0.2), value: fraction)
                } else {
                    // Runs off the clock, because there is no number to follow yet.
                    TimelineView(.animation) { time in
                        let t = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        Rectangle().fill(Color.accentColor).frame(width: space.size.width * 0.25).offset(x: space.size.width * (t * 1.25 - 0.25))
                    }
                }
            }
        }
        .frame(height: 2).clipped().accessibilityHidden(true)
    }
}

/// Unread, the way Mail shows it.
struct NewDot: View {
    var arrival: Arrival
    var body: some View {
        Circle().fill(Color.accentColor).frame(width: 8, height: 8)
            .help(arrival.text).accessibilityLabel(arrival.text)
            .transition(.scale.combined(with: .opacity))
    }
}

/// Slides in over the open project when someone else's commits arrive.
struct ArrivalBanner: View {
    var arrival: Arrival
    var show: () -> Void
    var dismiss: () -> Void
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "arrow.down.circle.fill").font(.system(size: 15)).foregroundStyle(Color.accentColor)
                .symbolEffect(.bounce, value: arrival.newest)
            Text(arrival.text).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Button("Show", action: show)
            Button(action: dismiss) { Image(systemName: "xmark") }.buttonStyle(.borderless).foregroundStyle(Color.soft)
                .help("Dismiss").accessibilityLabel("Dismiss")
        }
        .font(.system(size: 12.5)).controlSize(.small)
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.12)))
        .padding(.horizontal, 14).padding(.bottom, 10)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}
