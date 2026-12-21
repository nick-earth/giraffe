import SwiftUI

/// Along the bottom of the window: what fetching last did and when it's next. For one project, or for all of them.
struct StatusLine: View {
    @ObservedObject var store: Store
    @ObservedObject var fetches: FetchActivity
    var repo: Repo?

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.hairline)
            // Every second, so the countdown is true.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                HStack(spacing: 7) {
                    if busy { FetchRing(progress: repo.flatMap { fetches.progress[$0.id] } ?? .connecting) }
                    else { Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true) }
                    Text(last).lineLimit(1).truncationMode(.tail)
                    if !busy, let next { Text("·").foregroundStyle(Color.faint); Text(next).lineLimit(1).fixedSize() }
                    Spacer(minLength: 12)
                    Menu {
                        Toggle("Fetch Automatically", isOn: $store.autoFetch)
                        Text("The open project every 5 minutes, the others every 30")
                        Divider()
                        Button("Fetch All Projects") { store.fetchAll() }.disabled(!store.fetching.isEmpty)
                    } label: {
                        HStack(spacing: 4) {
                            Text(store.autoFetch ? "Automatic" : "Manual").fontWeight(.medium)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .semibold))
                        }
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("When Giraffe fetches").accessibilityLabel("Fetching: \(store.autoFetch ? "automatic" : "manual")")
                }
                .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Color.soft)
                .padding(.horizontal, 14).frame(height: 26)
            }
        }
        .background(Color.canvas)
    }

    private var remote: [Repo] { store.repos.filter { !$0.remotes.isEmpty } }
    private var busy: Bool { repo.map { fetches.active.contains($0.id) } ?? !fetches.active.isEmpty }
    private var problem: Fetcher.Problem? { repo.flatMap { store.fetchProblems[$0.id] } }
    private var dot: Color {
        if problem != nil { return .removed }
        return (repo.map { $0.lastFetch != nil && !$0.remotes.isEmpty } ?? remote.contains { $0.lastFetch != nil }) ? .added : .faint
    }

    private var last: String {
        guard let repo else {
            if busy { return fetches.total > 1 ? "Fetching \(min(fetches.done + 1, fetches.total)) of \(fetches.total)" : "Fetching…" }
            if remote.isEmpty { return "No project has a remote to fetch from" }
            let trouble = remote.filter { store.fetchProblems[$0.id] != nil }.count
            let when = remote.compactMap(\.lastFetch).max().map { "Last fetched \($0.ago)" } ?? "Not fetched yet"
            return when + (trouble > 0 ? ", \(plural(trouble, "project")) couldn’t be" : "")
        }
        if repo.remotes.isEmpty { return "No remote to fetch from" }
        if busy { return fetches.progress[repo.id]?.text.capitalizedFirst ?? "Waiting to fetch…" }
        if let problem { return problem.text.capitalizedFirst }
        let when = repo.lastFetch.map { "Fetched \($0.ago)" } ?? "Not fetched since it was cloned"
        return when + (store.arrivals[repo.id].map { ", " + $0.text } ?? "")
    }

    private var next: String? {
        guard let date = repo.map({ store.nextFetch($0) }) ?? remote.compactMap({ store.nextFetch($0) }).min() else { return nil }
        let s = Int(date.timeIntervalSinceNow.rounded(.up))
        return s <= 0 ? "Next any moment" : s < 60 ? "Next in \(s)s" : s < 5400 ? "Next in \((s + 59) / 60)m" : "Next in \((s + 1800) / 3600)h"
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
