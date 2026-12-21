import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// The sidebar's groups, kept in the app's settings.
@MainActor
final class GroupStore: ObservableObject {
    struct Editing: Identifiable {
        var group: ProjectGroup
        var isNew = false
        /// A project to put in the group once it's made.
        var project: String?
        var id: String { group.id }
    }

    @Published var saved = ProjectGroups(saved: UserDefaults.standard.data(forKey: "groups")) {
        didSet { if saved != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "groups") } }
    }
    @Published var shown = UserDefaults.standard.bool(forKey: "showGroups") {
        didSet { UserDefaults.standard.set(shown, forKey: "showGroups") }
    }
    @Published var editing: Editing?

    func new(with project: String? = nil) {
        // The first colour no group has yet, so they start out easy to tell apart.
        let used = Set(saved.groups.map(\.colour)), order = [4, 0, 2, 6, 1, 3, 7, 5]
        let colour = order.first { !used.contains($0) } ?? order[saved.groups.count % order.count]
        editing = Editing(group: ProjectGroup(colour: colour), isNew: true, project: project)
    }

    func finish(_ edited: Editing) {
        withAnimation(.snappy) {
            saved.save(edited.group)
            if let project = edited.project { saved.assign(project, to: edited.group.id) }
            if edited.isNew { shown = true }
        }
    }
}

extension ProjectGroup {
    static let symbols = ["folder.fill", "briefcase.fill", "house.fill", "person.2.fill", "star.fill", "heart.fill", "bolt.fill", "hammer.fill",
                          "globe", "server.rack", "shippingbox.fill", "paintbrush.fill", "gamecontroller.fill", "book.fill", "graduationcap.fill", "leaf.fill"]
    var tint: Color { Color(nsColor: Theme.palette.indices.contains(colour) ? Theme.palette[colour] : Theme.palette[4]) }
}

/// A project being dragged. A type of its own, so nothing else takes it for a folder to add or some text.
struct DraggedProject: Codable, Transferable {
    var id: String
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .giraffeProject) }
}
/// What a group takes: a project, or a folder from Finder, which would otherwise never reach the window behind it.
enum SidebarDrop: Transferable {
    case project(String), folder(URL)
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (project: DraggedProject) in SidebarDrop.project(project.id) })
        ProxyRepresentation(importing: { (folder: URL) in SidebarDrop.folder(folder) })
    }
}
extension UTType { static let giraffeProject = UTType(exportedAs: "earth.nick.giraffe.project") }

/// Beside the filter: one click between your groups and every project in a single list.
struct GroupsToggle: View {
    @ObservedObject var groups: GroupStore
    var body: some View {
        Button { groups.shown.toggle() } label: {
            Image(systemName: groups.shown ? "rectangle.3.group.fill" : "rectangle.3.group").contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(groups.shown ? Color.accentColor : .secondary)
        .help(groups.shown ? "Show every project in one list" : "Show your groups")
        .accessibilityLabel("Groups").accessibilityValue(groups.shown ? "On" : "Off")
        .contextMenu { Button("New Group…") { groups.new() } }
    }
}

/// The sidebar's sections while groups are on.
struct GroupSections<Row: View>: View {
    @ObservedObject var groups: GroupStore
    var repos: [Repo]
    var filtering: Bool
    /// The section a dragged project is over.
    @Binding var target: String?
    var addFolders: ([URL]) -> Void
    @ViewBuilder var row: (Repo) -> Row

    var body: some View {
        let byID = Dictionary(repos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        ForEach(groups.saved.sections(repos.map(\.id), filtering: filtering)) { section in
            Section(isExpanded: open(section.id)) {
                ForEach(section.projects.compactMap { byID[$0] }) { repo in
                    drop(row(repo), on: section.id)
                }
                if section.projects.isEmpty {
                    drop(Text("Drag projects here").font(.callout).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3), on: section.id)
                }
            } header: { drop(header(section), on: section.id) }
        }
        if !filtering {
            Button("New Group…") { groups.new() }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
    }

    /// While filtering every section is open, so a match is never hidden.
    private func open(_ id: String) -> Binding<Bool> {
        Binding(get: { filtering || !groups.saved.collapsed.contains(id) },
                set: { on in if !filtering { if on { groups.saved.collapsed.remove(id) } else { groups.saved.collapsed.insert(id) } } })
    }

    private func drop(_ view: some View, on id: String) -> some View {
        view.contentShape(Rectangle())
            .dropDestination(for: SidebarDrop.self) { dropped, _ in
                var folders: [URL] = []
                withAnimation(.snappy) {
                    for item in dropped {
                        switch item { case .project(let project): groups.saved.assign(project, to: id); case .folder(let url): folders.append(url) }
                    }
                }
                if !folders.isEmpty { addFolders(folders) }
                return !dropped.isEmpty
            } isTargeted: { over in if over { target = id } else if target == id { target = nil } }
    }

    @ViewBuilder private func header(_ section: ProjectGroups.Section) -> some View {
        let lit = target == section.id
        HStack(spacing: 6) {
            if let group = section.group {
                Image(systemName: group.symbol).foregroundStyle(group.tint).frame(width: 16).accessibilityHidden(true)
                Text(group.name).lineLimit(1)
            } else { Text("Other projects") }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .background { if lit { RoundedRectangle(cornerRadius: 6, style: .continuous).fill((section.group?.tint ?? .soft).opacity(0.22)).padding(.leading, -5).padding(.trailing, 8) } }
        .contextMenu {
            if let group = section.group {
                Button("Edit…") { groups.editing = .init(group: group) }
                Divider()
                Button("Move Up") { withAnimation(.snappy) { groups.saved.move(group.id, by: -1) } }.disabled(groups.saved.groups.first == group)
                Button("Move Down") { withAnimation(.snappy) { groups.saved.move(group.id, by: 1) } }.disabled(groups.saved.groups.last == group)
                Divider()
                Button("Delete Group") { withAnimation(.snappy) { groups.saved.delete(group.id) } }
            }
        }
    }
}

/// A project's right-click choice of group.
struct GroupMenu: View {
    @ObservedObject var groups: GroupStore
    var project: String
    var body: some View {
        Menu("Group") {
            Picker("Group", selection: Binding(get: { groups.saved.group(of: project)?.id }, set: { id in withAnimation(.snappy) { groups.saved.assign(project, to: id) } })) {
                ForEach(groups.saved.groups) { Label($0.name, systemImage: $0.symbol).tag(String?.some($0.id)) }
                Text("None").tag(String?.none)
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("New Group…") { groups.new(with: project) }
        }
    }
}

/// Makes a group or changes one: its name, colour and symbol.
struct GroupEditor: View {
    var groups: GroupStore
    @State var draft: GroupStore.Editing
    @Environment(\.dismiss) private var dismiss
    @FocusState private var naming: Bool

    var body: some View {
        let nameless = draft.group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.isNew ? "New Group" : "Edit Group").font(.headline)
            HStack(spacing: 9) {
                Image(systemName: draft.group.symbol).font(.system(size: 15)).foregroundStyle(draft.group.tint).frame(width: 22).accessibilityHidden(true)
                TextField("Name", text: $draft.group.name).focused($naming)
            }
            HStack(spacing: 0) {
                ForEach(Theme.palette.indices, id: \.self) { i in
                    pick(draft.group.colour == i, Self.colours[i], width: 30) { draft.group.colour = i } label: {
                        Circle().fill(Color(nsColor: Theme.palette[i])).frame(width: 16, height: 16)
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 0), count: 8), alignment: .leading, spacing: 4) {
                ForEach(ProjectGroup.symbols, id: \.self) { symbol in
                    pick(draft.group.symbol == symbol, symbol.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " "), width: 30) { draft.group.symbol = symbol } label: {
                        Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(draft.group.symbol == symbol ? draft.group.tint : .soft)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Create" : "Save") { groups.finish(draft); dismiss() }.keyboardShortcut(.defaultAction).disabled(nameless)
            }
            .padding(.top, 2)
        }
        .padding(18).frame(width: 276)
        .onAppear { naming = true }
    }

    private static let colours = ["Red", "Amber", "Green", "Teal", "Blue", "Indigo", "Purple", "Pink"]

    private func pick(_ on: Bool, _ name: String, width: CGFloat, _ action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            label().frame(width: width - 2, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.ink.opacity(on ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).frame(width: width)
        .help(name.capitalized).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}
