import AppKit
import SwiftUI

/// Changed files grouped under their folders, Finder style, for uncommitted work and for commits. Folders start open; a folder holding nothing but one
/// other folder shares its row ("Sources/App/Views"), so deep paths don't march off to the right.
struct ChangeTree: View {
    @ObservedObject var model: ProjectModel
    var files: [FileChange]
    /// The checkout the paths are relative to.
    var root: String
    /// Uncommitted work, whose files are on disk as listed. A commit's files may since have moved or gone, so
    /// those only offer Show in Finder when they're there now.
    var live = true
    /// Folders the person has closed, by path. Everything else is open.
    @State private var closed: Set<String> = []

    final class Folder {
        var name: String
        var path: String
        var folders: [String: Folder] = [:]
        var files: [FileChange] = []
        init(name: String, path: String) { self.name = name; self.path = path }

        var allFiles: [FileChange] { files + folders.values.flatMap(\.allFiles) }
        var sortedFolders: [Folder] { folders.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        var sortedFiles: [FileChange] { files.sorted { ChangeTree.name($0).localizedStandardCompare(ChangeTree.name($1)) == .orderedAscending } }
    }

    enum Row: Identifiable {
        case folder(Folder, depth: Int)
        case file(FileChange, depth: Int)
        var id: String {
            switch self {
            case .folder(let f, _): "d:" + f.path
            case .file(let f, _): "f:" + f.path
            }
        }
    }

    static func name(_ file: FileChange) -> String {
        let isFolder = file.path.hasSuffix("/")
        return ((isFolder ? String(file.path.dropLast()) : file.path) as NSString).lastPathComponent + (isFolder ? "/" : "")
    }

    static func build(_ files: [FileChange]) -> Folder {
        let top = Folder(name: "", path: "")
        for file in files {
            // An untracked folder comes as "dir/": it sits in its parent as an entry of its own.
            let trimmed = file.path.hasSuffix("/") ? String(file.path.dropLast()) : file.path
            var node = top
            for part in trimmed.split(separator: "/").dropLast() {
                let path = node.path.isEmpty ? String(part) : node.path + "/" + part
                if let next = node.folders[String(part)] { node = next } else {
                    let next = Folder(name: String(part), path: path)
                    node.folders[String(part)] = next
                    node = next
                }
            }
            node.files.append(file)
        }
        // Join chains of single folders.
        func squash(_ folder: Folder) {
            for child in folder.folders.values {
                while child.files.isEmpty, child.folders.count == 1, let only = child.folders.values.first {
                    child.name += "/" + only.name
                    child.path = only.path
                    child.folders = only.folders
                    child.files = only.files
                }
                squash(child)
            }
        }
        squash(top)
        return top
    }

    private func rows(_ folder: Folder, depth: Int = 0) -> [Row] {
        var out: [Row] = []
        for child in folder.sortedFolders {
            out.append(.folder(child, depth: depth))
            if !closed.contains(child.path) { out += rows(child, depth: depth + 1) }
        }
        out += folder.sortedFiles.map { .file($0, depth: depth) }
        return out
    }

    var body: some View {
        let top = Self.build(files)
        LazyVStack(spacing: 1) {
            ForEach(rows(top)) { row in
                switch row {
                case .folder(let folder, let depth):
                    FolderRow(folder: folder, depth: depth, open: !closed.contains(folder.path), root: root, live: live,
                              toggle: { toggle(folder.path) }, setAll: { setAll(folder, open: $0) })
                case .file(let file, let depth):
                    ChangeRow(model: model, file: file, depth: depth, root: root, live: live)
                }
            }
        }
    }

    private func toggle(_ path: String) {
        if closed.contains(path) { closed.remove(path) } else { closed.insert(path) }
    }

    /// Opens or closes a folder and every folder inside it.
    private func setAll(_ folder: Folder, open: Bool) {
        var paths: [String] = []
        func walk(_ f: Folder) { paths.append(f.path); f.folders.values.forEach(walk) }
        walk(folder)
        if open { closed.subtract(paths) } else { closed.formUnion(paths) }
    }
}

/// Where a path in the checkout lives on disk, and the two things to do with it. Neither touches the repository.
enum ChangePath {
    static func full(_ relative: String, in root: String) -> String {
        let trimmed = relative.hasSuffix("/") ? String(relative.dropLast()) : relative
        return (root as NSString).appendingPathComponent(trimmed)
    }

    static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    /// A deleted file isn't there to select, so this shows the nearest folder that still is.
    static func reveal(_ path: String, root: String) {
        var target = path
        while !FileManager.default.fileExists(atPath: target), target.count > root.count {
            target = (target as NSString).deletingLastPathComponent
        }
        if target == path { Opener.reveal(target) }
        else { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: target) }
    }
}

/// Show in Finder and Copy Path, faded in while the pointer is over the row.
private struct RowActions: View {
    var path: String
    var root: String
    var gone: Bool
    /// False hides Show in Finder, for a commit's file that isn't on disk now.
    var reveal = true
    var body: some View {
        HStack(spacing: 2) {
            if reveal { button("folder", gone ? "Show the folder it was in, in Finder" : "Show in Finder") { ChangePath.reveal(path, root: root) } }
            button("doc.on.doc", "Copy path") { Opener.copy(path) }
        }
    }
    private func button(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Color.soft)
                .frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The +12 −3 at the end of a row, which makes way for the actions on hover.
private struct Counts: View {
    var additions: Int
    var deletions: Int
    var body: some View {
        HStack(spacing: 5) {
            if additions > 0 { Text("+\(additions)").foregroundStyle(Color.added) }
            if deletions > 0 { Text("−\(deletions)").foregroundStyle(Color.removed) }
        }
        .font(.system(size: 11).monospacedDigit())
    }
}

private let indent: CGFloat = 14

struct FolderRow: View {
    var folder: ChangeTree.Folder
    var depth: Int
    var open: Bool
    var root: String
    var live: Bool
    var toggle: () -> Void
    var setAll: (Bool) -> Void
    @State private var hover = false

    var body: some View {
        let files = folder.allFiles
        let path = ChangePath.full(folder.path, in: root)
        let there = live || ChangePath.exists(path)
        Button {
            // Option-click opens or closes everything inside too, as in Finder.
            if NSEvent.modifierFlags.contains(.option) { setAll(!open) } else { withAnimation(.easeOut(duration: 0.12)) { toggle() } }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.faint)
                    .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                Image(systemName: open ? "folder" : "folder.fill").font(.system(size: 11.5)).foregroundStyle(Color.soft)
                Text(folder.name).font(.system(size: 12.5)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                Text("\(files.count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.faint)
                Spacer(minLength: 4)
                ZStack(alignment: .trailing) {
                    Counts(additions: files.compactMap(\.additions).reduce(0, +), deletions: files.compactMap(\.deletions).reduce(0, +))
                        .opacity(hover ? 0 : 1)
                    RowActions(path: path, root: root, gone: false, reveal: there).opacity(hover ? 1 : 0).allowsHitTesting(hover)
                }
            }
            .padding(.leading, 8 + CGFloat(depth) * indent).padding(.trailing, 8).padding(.vertical, 4)
        }
        .buttonStyle(QuietButton())
        .onHover { hover = $0 }
        .help(folder.path)
        .contextMenu {
            if there { Button("Show in Finder") { ChangePath.reveal(path, root: root) } }
            Button("Copy Path") { Opener.copy(path) }
            Button("Copy Relative Path") { Opener.copy(folder.path) }
            Divider()
            Button("Expand All Inside") { setAll(true) }
            Button("Collapse All Inside") { setAll(false) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Folder \(folder.path), \(plural(files.count, "change")), \(open ? "expanded" : "collapsed")")
    }
}

struct ChangeRow: View {
    @ObservedObject var model: ProjectModel
    var file: FileChange
    var depth: Int
    var root: String
    var live: Bool
    @State private var hover = false

    var body: some View {
        let path = ChangePath.full(file.path, in: root)
        let there = live || ChangePath.exists(path)
        let chosen = model.file?.path == file.path
        Button { chosen ? model.closeFile() : model.open(file) } label: {
            HStack(spacing: 6) {
                // Lines up with the folder chevrons above.
                Color.clear.frame(width: 12, height: 1)
                Text(letter).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(tint).frame(width: 13).help(word)
                Text(ChangeTree.name(file)).font(.system(size: 12.5)).foregroundStyle(tint).lineLimit(1).truncationMode(.middle)
                    .strikethrough(file.status == "D", color: tint).layoutPriority(1)
                if let old = file.oldPath {
                    Text("from \((old as NSString).lastPathComponent)").font(.system(size: 11)).foregroundStyle(Color.faint).lineLimit(1).truncationMode(.middle)
                        .help("Renamed from \(old)")
                }
                Spacer(minLength: 4)
                ZStack(alignment: .trailing) {
                    Counts(additions: file.additions ?? 0, deletions: file.deletions ?? 0).opacity(hover ? 0 : 1)
                    RowActions(path: path, root: root, gone: live && file.status == "D", reveal: there).opacity(hover ? 1 : 0).allowsHitTesting(hover)
                }
            }
            .padding(.leading, 8 + CGFloat(depth) * indent).padding(.trailing, 8).padding(.vertical, 4)
        }
        .buttonStyle(QuietButton(selected: chosen))
        .onHover { hover = $0 }
        .help(file.path)
        .contextMenu {
            if there { Button(live && file.status == "D" ? "Show Folder in Finder" : "Show in Finder") { ChangePath.reveal(path, root: root) } }
            Button("Copy Path") { Opener.copy(path) }
            Button("Copy Relative Path") { Opener.copy(file.path) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(word): \(file.path)")
    }

    private var letter: String { file.letter }
    private var word: String { file.word }
    private var tint: Color { file.tint }
}
