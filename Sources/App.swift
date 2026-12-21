import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) { Updater.shared.start() }
}

@main
struct GiraffeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store()
    @ObservedObject private var updater = Updater.shared
    @AppStorage("syntax") private var colourCode = true
    @AppStorage("animateNew") private var animateNew = true

    var body: some Scene {
        Window("Giraffe", id: "main") {
            RootView(store: store)
                .frame(minWidth: 860, minHeight: 520)
                #if SNAPSHOT
                .onAppear { Snapshot.start(store) }
                #endif
        }
        .defaultSize(width: 1360, height: 860)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Giraffe") { About.show() }
            }
            CommandGroup(after: .appInfo) {
                Button(updater.busy ? "Checking for Updates…" : "Check for Updates…") { Task { await updater.check(manual: true) } }
                    .disabled(updater.busy)
                Toggle("Check for Updates Automatically", isOn: Binding(get: { updater.automatic == true }, set: { updater.automatic = $0 }))
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Folder…") { store.chooseFolder() }.keyboardShortcut("o")
                Button("Go to Project or Branch…") { store.quickOpen.toggle() }.keyboardShortcut("k").disabled(store.repos.isEmpty)
            }
            CommandGroup(before: .sidebar) {
                Button("Needs You") { store.selection = Store.overview }.keyboardShortcut("0")
                Button("Show or Hide Details") { store.project.panelShown.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
                Button("Refresh") { Task { await store.scan() } }.keyboardShortcut("r")
                Divider()
                Button("Fetch This Project") { if let id = store.selection { Task { await store.fetch(id) } } }
                    .keyboardShortcut("f", modifiers: [.command, .shift]).disabled(store.selection == nil || store.selection == Store.overview)
                Button("Fetch All Projects") { store.fetchAll() }.disabled(store.repos.isEmpty)
                Toggle("Fetch Automatically", isOn: $store.autoFetch)
                Divider()
                Toggle("Colour Code in Diffs", isOn: $colourCode)
                Toggle("Animate New Commits", isOn: $animateNew)
                Divider()
            }
        }
        Settings { SettingsView(store: store) }
    }
}

struct SettingsView: View {
    @ObservedObject var store: Store
    @ObservedObject private var updater = Updater.shared
    @AppStorage("syntax") private var colourCode = true
    @AppStorage("animateNew") private var animateNew = true
    @AppStorage("askGitHub") private var askGitHub = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $store.autoFetch) {
                    Text("Fetch automatically")
                    Text("The open project every 5 minutes, the others every 30.")
                }
                Toggle(isOn: $animateNew) {
                    Text("Animate new commits")
                    Text("They unfold into the graph and glow. When off, they appear straight away with a still tint.")
                }
            }
            Section { Toggle("Colour code in diffs", isOn: $colourCode) }
            Section {
                Toggle(isOn: $askGitHub) {
                    Text("Check signatures with GitHub")
                    Text("When this Mac can’t check the signed commit you’re viewing, asks GitHub, sending the repository’s name and the commit’s hash. Public projects on GitHub only.")
                }
            }
            Section { Toggle("Check for updates automatically", isOn: Binding(get: { updater.automatic == true }, set: { updater.automatic = $0 })) }
        }
        .formStyle(.grouped).frame(width: 440).fixedSize()
    }
}

struct RootView: View {
    @ObservedObject var store: Store

    var body: some View {
        Group {
            if store.gitMissing {
                ContentUnavailableView("Git isn’t installed", systemImage: "terminal",
                                       description: Text("Giraffe reads your projects with git. In Terminal, run xcode-select --install, then reopen Giraffe."))
            } else if store.roots.isEmpty {
                Welcome(store: store)
            } else {
                NavigationSplitView {
                    Sidebar(store: store).navigationSplitViewColumnWidth(min: 200, ideal: 245, max: 360)
                } detail: {
                    if store.selection == nil || store.selection == Store.overview {
                        if store.repos.isEmpty {
                            if store.scanning { ProgressView("Looking for projects…") } else {
                                ContentUnavailableView {
                                    Label("No git projects found", systemImage: "folder.badge.questionmark")
                                } description: { Text("Giraffe looked up to five folders deep in \(store.roots.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: ", ")).") }
                                    actions: { Button("Add Folder…") { store.chooseFolder() } }
                            }
                        } else { NeedsView(store: store) }
                    } else { ProjectView(store: store, model: store.project, fetches: store.fetches) }
                }
            }
        }
        .overlay { if store.quickOpen { QuickOpen(store: store) } }
        .dropDestination(for: URL.self) { urls, _ in store.add(urls); return !urls.isEmpty }
    }
}

struct Welcome: View {
    @ObservedObject var store: Store
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112).accessibilityHidden(true)
            Text("See every branch you have").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color.ink)
            Text("Choose the folder you keep your projects in. Giraffe finds every git project inside and never changes your files or branches.")
                .multilineTextAlignment(.center).foregroundStyle(Color.soft).frame(maxWidth: 380)
            Button("Choose Folder…") { store.chooseFolder() }
                .controlSize(.large).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.canvas)
    }
}

/// ⌘K: jump to any project or branch by typing part of its name.
struct QuickOpen: View {
    @ObservedObject var store: Store
    @FocusState private var typing: Bool

    var body: some View {
        let jumps = store.jumps
        ZStack(alignment: .top) {
            Color.black.opacity(0.22).ignoresSafeArea().onTapGesture { store.quickOpen = false }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.soft)
                    TextField("Go to a project or branch", text: $store.quickQuery)
                        .textFieldStyle(.plain).focused($typing)
                        .onSubmit { if jumps.indices.contains(store.quickIndex) { store.take(jumps[store.quickIndex]) } }
                        .onKeyPress(.downArrow) { store.quickIndex = min(store.quickIndex + 1, max(0, jumps.count - 1)); return .handled }
                        .onKeyPress(.upArrow) { store.quickIndex = max(0, store.quickIndex - 1); return .handled }
                        .onExitCommand { store.quickOpen = false }
                }
                .font(.system(size: 17)).padding(.horizontal, 18).padding(.vertical, 15)
                Divider().overlay(Color.hairline)
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(jumps.enumerated()), id: \.element.id) { i, jump in
                                Button { store.take(jump) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: jump.symbol).foregroundStyle(Color.soft).frame(width: 18)
                                        BranchName(name: jump.title, size: 13.5)
                                        Text(jump.detail).font(.system(size: 12)).foregroundStyle(Color.soft).lineLimit(1)
                                        Spacer()
                                        if jump.date > .distantPast { Text(jump.date.short).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Color.faint) }
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                }
                                .buttonStyle(QuietButton(selected: i == store.quickIndex)).id(jump.id)
                            }
                            if jumps.isEmpty { Text("Nothing matches “\(store.quickQuery)”.").foregroundStyle(Color.soft).padding(24) }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: store.quickIndex) { _, i in if jumps.indices.contains(i) { reader.scrollTo(jumps[i].id) } }
                }
            }
            .frame(width: 560)
            .fixedSize(horizontal: false, vertical: true)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.raised))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline))
            .shadow(color: .black.opacity(0.28), radius: 34, y: 14)
            .padding(.top, 70)
        }
        .onAppear { typing = true }
    }
}
