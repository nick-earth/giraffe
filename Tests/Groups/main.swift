import Foundation

// Checks the sidebar's groups: putting projects in and out, moving and deleting groups, and reading saved ones back,
// however damaged. Run with ./Tests/groups.sh

var failures = 0, passes = 0
func check(_ ok: Bool, _ what: String) { if ok { passes += 1 } else { print("  FAIL ", what); failures += 1 } }
func names(_ sections: [ProjectGroups.Section]) -> [String] { sections.map { ($0.group?.name ?? "other") + ":" + $0.projects.joined() } }

let work = ProjectGroup(name: "Work"), home = ProjectGroup(name: "Home"), projects = ["a", "b", "c", "d"]
var g = ProjectGroups()
check(names(g.sections(projects)) == ["other:abcd"], "with no groups, everything is in Other")
g.save(work); g.save(home)
g.save(ProjectGroup(name: "  "))
check(g.groups.map(\.name) == ["Work", "Home"], "a group needs a name")

g.assign("c", to: work.id); g.assign("a", to: work.id); g.assign("d", to: home.id)
check(names(g.sections(projects)) == ["Work:ac", "Home:d", "other:b"], "grouped, in the order the projects came")
g.assign("a", to: home.id)
check(names(g.sections(projects)) == ["Work:c", "Home:ad", "other:b"], "a project is only ever in one group")
g.assign("b", to: "nowhere")
check(g.group(of: "b") == nil, "a group that doesn't exist takes nothing")
g.assign("a", to: ProjectGroups.other); g.assign("d", to: nil)
check(names(g.sections(projects)) == ["Work:c", "Home:", "other:abd"], "taken out again, and an empty group still shows")
check(names(g.sections(["a", "c"], filtering: true)) == ["Work:c", "other:a"], "filtering hides groups with no match")
check(names(g.sections(["c"])) == ["Work:c", "Home:"], "no Other when nothing is in it")

g.move(home.id, by: -1)
check(g.groups.map(\.name) == ["Home", "Work"], "moved up")
g.move(home.id, by: -1); g.move(work.id, by: 1); g.move("nowhere", by: 1)
check(g.groups.map(\.name) == ["Home", "Work"], "can't move past either end")
var renamed = work; renamed.name = " Day job "; renamed.colour = 2
g.save(renamed)
check(g.groups.map(\.name) == ["Home", "Day job"] && g.group(of: "c")?.colour == 2, "edited in place, projects kept")

g.assign("not found today", to: home.id); g.collapsed = [home.id, ProjectGroups.other]
let data = try! JSONEncoder().encode(g)
check(ProjectGroups(saved: data) == g, "saved and read back the same, even for a project that isn't around")

g.delete(work.id)
check(names(g.sections(projects)) == ["Home:", "other:abcd"], "deleting a group keeps its projects")
g.delete(home.id)
check(g.members.isEmpty && g.collapsed == [ProjectGroups.other], "and leaves nothing behind")

for bad in ["", "null", "[]", "{", "{}", #"{"groups":7,"members":{},"collapsed":[]}"#, #"{"groups":[{"id":"x"}],"members":{},"collapsed":[]}"#] {
    check(ProjectGroups(saved: Data(bad.utf8)) == ProjectGroups(), "unreadable settings mean no groups: \(bad)")
}
check(ProjectGroups(saved: nil) == ProjectGroups(), "no settings mean no groups")
let one = #"{"id":"x","name":"X","colour":99,"symbol":"nope"}"#
let odd = ProjectGroups(saved: Data(#"{"groups":[\#(one),\#(one),{"id":"other","name":"O","colour":1,"symbol":"star"}],"members":{"a":"x","b":"gone"},"collapsed":["gone"]}"#.utf8))
check(names(odd.sections(["a", "b"])) == ["X:a", "other:b"] && odd.collapsed.isEmpty, "repeats and dead ends are dropped")

print("  \(passes) checks passed")
if failures > 0 { print("\(failures) failed"); exit(1) }
