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
        .help(progress.text.capitalizedFirst)
        .accessibilityLabel(progress.text)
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
