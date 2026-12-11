import SwiftUI

private enum ExplorerRow: Identifiable {
    case dir(DirNode)
    case file(FileItem)
    case loose(size: Int64, count: Int)

    var id: AnyHashable {
        switch self {
        case .dir(let d): AnyHashable(ObjectIdentifier(d))
        case .file(let f): AnyHashable(ObjectIdentifier(f))
        case .loose: AnyHashable("loose")
        }
    }
    var size: Int64 {
        switch self {
        case .dir(let d): d.size
        case .file(let f): f.size
        case .loose(let s, _): s
        }
    }

    static func rows(for node: DirNode) -> [ExplorerRow] {
        var rows: [ExplorerRow] = node.children.map { .dir($0) } + node.files.map { .file($0) }
        rows.sort { $0.size > $1.size }
        let loose = node.looseSize
        if loose > 0 { rows.append(.loose(size: loose, count: node.looseCount)) }
        return rows
    }
}

struct ExplorerView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<AnyHashable>()

    var body: some View {
        let _ = model.revision
        if let cur = model.current {
            let rows = ExplorerRow.rows(for: cur)
            VStack(spacing: 0) {
                Breadcrumbs(node: cur)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                Divider()
                if cur.truncated && !cur.pending && rows.isEmpty {
                    NotIndexed(node: cur)
                } else {
                    List(rows, selection: $selection) { row in
                        rowView(row, total: cur.size)
                    }
                    .contextMenu(forSelectionType: AnyHashable.self) { ids in
                        menu(for: resolve(ids, in: rows))
                    } primaryAction: { ids in
                        let chosen = resolve(ids, in: rows)
                        if chosen.dirs.count == 1, chosen.files.isEmpty {
                            model.open(chosen.dirs[0])
                        } else if let f = chosen.files.first {
                            model.reveal(f.path)
                        }
                    }
                }
                Divider()
                footer(rows: rows)
            }
            .onChange(of: ObjectIdentifier(cur)) { selection = [] }
        } else {
            ScanPrompt()
        }
    }

    @ViewBuilder private func rowView(_ row: ExplorerRow, total: Int64) -> some View {
        switch row {
        case .dir(let d):
            SizeRow(icon: d.isProtected ? "lock.fill" : "folder.fill",
                    iconColor: d.isProtected ? .secondary : .accentColor,
                    name: d.name, size: d.size, total: total,
                    tag: d.artifact?.rawValue,
                    detail: detail(d),
                    locked: d.unreadable, pending: d.pending,
                    dimmed: d.isProtected || d.unmeasured,
                    onTrash: d.isProtected ? nil : { trash(dirs: [d], files: []) })
        case .file(let f):
            SizeRow(icon: "doc.fill", iconColor: .secondary, name: f.displayName, size: f.size, total: total,
                    detail: Fmt.ago(f.mtime), onTrash: { trash(dirs: [], files: [f]) })
        case .loose(let size, let count):
            SizeRow(icon: "ellipsis.circle", iconColor: .secondary,
                    name: count == 1 ? "1 smaller file" : "\(count.formatted()) smaller files", size: size, total: total)
                .foregroundStyle(.secondary)
        }
    }

    private func detail(_ d: DirNode) -> String {
        if d.skipped { return "not scanned" }
        if d.isProtected { return "skipped: macOS asks first" }
        if d.unmeasured { return "not measured" }
        if d.truncated { return "\(Fmt.files(d.fileCount)) · not listed" }
        return Fmt.files(d.fileCount)
    }

    private func trash(dirs: [DirNode], files: [FileItem]) {
        model.trash(dirs: dirs, files: files)
        selection = []
    }

    private func resolve(_ ids: Set<AnyHashable>, in rows: [ExplorerRow]) -> (dirs: [DirNode], files: [FileItem]) {
        var dirs: [DirNode] = []
        var files: [FileItem] = []
        for r in rows where ids.contains(r.id) {
            switch r {
            case .dir(let d): dirs.append(d)
            case .file(let f): files.append(f)
            case .loose: break
            }
        }
        return (dirs, files)
    }

    @ViewBuilder private func menu(for chosen: (dirs: [DirNode], files: [FileItem])) -> some View {
        let paths = chosen.dirs.map(\.path) + chosen.files.map(\.path)
        if !paths.isEmpty {
            if chosen.dirs.count == 1, chosen.files.isEmpty {
                let d = chosen.dirs[0]
                Button(d.truncated ? "List Contents" : "Open") { model.open(d) }
                Button("Rescan This Folder") { model.refresh(d) }
                    .disabled(model.isScanning || d.skipped)
            }
            Button("Show in Finder") { paths.forEach(model.reveal) }
            Button("Copy Path") { model.copyPath(paths.joined(separator: "\n")) }
            Divider()
            Button("Move to Trash", role: .destructive) { trash(dirs: chosen.dirs, files: chosen.files) }
        }
    }

    private func footer(rows: [ExplorerRow]) -> some View {
        let chosen = resolve(selection, in: rows)
        let selectedSize = chosen.dirs.reduce(Int64(0)) { $0 + $1.size } + chosen.files.reduce(Int64(0)) { $0 + $1.size }
        return HStack {
            Text("Double-click a folder to open it · Hover a row to trash it · Right-click for more")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if selectedSize > 0 {
                Text("\(chosen.dirs.count + chosen.files.count) selected · \(Fmt.size(selectedSize))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Move to Trash") { trash(dirs: chosen.dirs, files: chosen.files) }
                    .keyboardShortcut(.delete, modifiers: .command)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct NotIndexed: View {
    @Environment(AppModel.self) private var model
    let node: DirNode

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.stack.3d.down.right")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
            Text("\(Fmt.size(node.size)) in \(Fmt.files(node.fileCount))")
                .font(.title3.weight(.semibold))
            Text("This folder is at the depth limit, so the scan only added it up.")
                .foregroundStyle(.secondary)
            Button("List Contents") { model.refresh(node) }
                .buttonStyle(.borderedProminent)
                .disabled(model.isScanning)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Breadcrumbs: View {
    @Environment(AppModel.self) private var model
    let node: DirNode

    var body: some View {
        let _ = model.revision
        HStack(spacing: 6) {
            Button {
                if let p = node.parent { model.current = p }
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)
            .disabled(node.parent == nil)
            .keyboardShortcut(.upArrow, modifiers: .command)
            .help("Up one level (⌘↑)")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(node.ancestors.enumerated()), id: \.offset) { i, n in
                        if i > 0 {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        Button(i == 0 ? Fmt.tilde(n.path) : n.name) { model.current = n }
                            .buttonStyle(.plain)
                            .fontWeight(n === node ? .semibold : .regular)
                            .foregroundStyle(n === node ? .primary : .secondary)
                    }
                }
            }
            Spacer()
            if node.pending { ProgressView().controlSize(.small) }
            Text("\(Fmt.size(node.size)) · \(Fmt.files(node.fileCount))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button {
                model.refresh(node)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(model.isScanning || node.pending || node.parent == nil)
            .help(node.parent == nil ? "Use Scan in the toolbar to rescan everything" : "Rescan this folder")
        }
    }
}
