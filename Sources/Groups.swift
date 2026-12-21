import Foundation

/// A named, coloured place in the sidebar to keep projects together.
struct ProjectGroup: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name = ""
    /// Which of the app's eight colours.
    var colour = 4
    /// An SF Symbol.
    var symbol = "folder.fill"
}

/// Every group and what's in it. Projects are known by their .git folder, and one that isn't around just now (its
/// folder was removed, or a drive isn't plugged in) keeps its place for when it's back.
struct ProjectGroups: Codable, Equatable {
    struct Section: Identifiable, Equatable {
        /// Nil for the projects in no group.
        var group: ProjectGroup?
        var projects: [String]
        var id: String { group?.id ?? ProjectGroups.other }
    }
    static let other = "other"

    private(set) var groups: [ProjectGroup] = []
    /// Project to group.
    private(set) var members: [String: String] = [:]
    var collapsed: Set<String> = []

    init() {}

    /// Anything unreadable means no groups, and anything pointing nowhere is dropped.
    init(saved: Data?) {
        guard let saved, let read = try? JSONDecoder().decode(ProjectGroups.self, from: saved) else { return }
        var ids = Set<String>()
        groups = read.groups.filter { $0.id != Self.other && ids.insert($0.id).inserted }
        members = read.members.filter { ids.contains($0.value) }
        collapsed = read.collapsed.intersection(ids.union([Self.other]))
    }

    func group(of project: String) -> ProjectGroup? { groups.first { $0.id == members[project] } }

    /// Adds the group, or changes the one with its id. A group always has a name.
    mutating func save(_ group: ProjectGroup) {
        var group = group
        group.name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !group.name.isEmpty else { return }
        if let i = groups.firstIndex(where: { $0.id == group.id }) { groups[i] = group } else { groups.append(group) }
    }

    /// Puts a project in a group, taking it out of any other. Nil, or `other`, just takes it out.
    mutating func assign(_ project: String, to group: String?) {
        guard let group, group != Self.other else { members[project] = nil; return }
        if groups.contains(where: { $0.id == group }) { members[project] = group }
    }

    mutating func move(_ id: String, by step: Int) {
        guard let i = groups.firstIndex(where: { $0.id == id }), groups.indices.contains(i + step) else { return }
        groups.insert(groups.remove(at: i), at: i + step)
    }

    /// Its projects stay, in no group.
    mutating func delete(_ id: String) {
        groups.removeAll { $0.id == id }
        members = members.filter { $0.value != id }
        collapsed.remove(id)
    }

    /// The projects under their groups, each keeping the order it came in, with the rest last. While filtering, a group
    /// with nothing to show is left out.
    func sections(_ projects: [String], filtering: Bool = false) -> [Section] {
        let sorted = Dictionary(grouping: projects) { members[$0] ?? Self.other }
        let named = groups.map { Section(group: $0, projects: sorted[$0.id] ?? []) }.filter { !filtering || !$0.projects.isEmpty }
        return named + (sorted[Self.other].map { [Section(group: nil, projects: $0)] } ?? [])
    }
}
