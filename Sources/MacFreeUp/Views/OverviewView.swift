import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SummaryCard()
                if model.root != nil { AccessBanner() }
                ProtectedFoldersCard()
                ScanSummary()
                ForEach(CleanCategory.allCases) { c in
                    CategorySection(category: c)
                }
            }
            .padding(24)
            .frame(maxWidth: 1240, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Privacy

/// Without Full Disk Access, Downloads and the Desktop are left out instead of making macOS ask
/// for each. This offers the one grant that covers everything, once.
private struct ProtectedFoldersCard: View {
    @Environment(AppModel.self) private var model
    @AppStorage("protectedCardDismissed") private var dismissed = false

    var body: some View {
        let scanBannerShown = model.root != nil && (model.protectedCount > 0 || model.unreadableCount > 0)
        if !model.hasFullDiskAccess && model.settings.skipProtected && !dismissed && !scanBannerShown {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title3)
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Downloads and Desktop aren't checked yet").fontWeight(.semibold)
                    Text("macOS asks permission for each of these folders. Grant Full Disk Access once to include unfinished downloads, duplicates and old screenshots without any prompts.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Not Now") { dismissed = true }
                Button("Ask Each Time") { model.askForProtectedFolders() }
                    .help("Check them now; macOS asks once for each folder")
                Button("Grant Full Disk Access…") { model.openFullDiskAccess() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

// MARK: - Summary

private struct SummaryCard: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false

    var body: some View {
        let running = model.runningBundleIDs
        let safe = model.targets.filter { $0.isSafe && $0.canClean(running: running) }
        let safeSize = safe.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        let measuring = !model.measuringTargets.isEmpty
        Card(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    if let v = model.volume {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(v.name.uppercased())
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(Fmt.size(v.available))
                                    .font(.system(size: 32, weight: .bold, design: .rounded))
                                Text("available").font(.title3).foregroundStyle(.secondary)
                            }
                            Text("\(Fmt.size(v.used)) used of \(Fmt.size(v.total))")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        HStack(spacing: 6) {
                            if model.freeingSpace {
                                ProgressView().controlSize(.mini)
                                Text("Freeing space in the background…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if measuring {
                                ProgressView().controlSize(.mini)
                            }
                            Text("CAN BE FREED")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text(Fmt.size(model.reclaimable))
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(.green)
                            .contentTransition(.numericText())
                        HStack(spacing: 8) {
                            Button {
                                model.rediscoverTargets()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .help("Measure all caches again (⇧⌘R)")
                            .disabled(measuring)
                            Button("Clean Safe Caches (\(Fmt.size(safeSize)))…") { confirm = true }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .disabled(safe.isEmpty)
                                .help("Deletes every cache that's recreated automatically. Items with a warning sign aren't included.")
                        }
                    }
                }
                DiskBar()
            }
        }
        .confirmationDialog("Clean \(safe.count) caches (\(Fmt.size(safeSize)))?", isPresented: $confirm) {
            Button("Clean \(Fmt.size(safeSize))", role: .destructive) { model.clean(safe) }
        } message: {
            Text(safe.map { "\($0.title) · \(Fmt.size($0.size ?? 0))" }.joined(separator: "\n")
                 + "\n\nThese are recreated automatically when needed. Trash, old sessions, models and other items with a warning are left alone.")
        }
    }
}

/// Disk usage split into what each category could free, the rest of the used space, and free space.
private struct DiskBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let v = model.volume, v.total > 0 {
            let parts = CleanCategory.allCases.map { c in
                (c, model.targets.filter { $0.category == c }.reduce(Int64(0)) { $0 + ($1.size ?? 0) })
            }
            let freeable = parts.reduce(Int64(0)) { $0 + $1.1 }
            let other = max(v.used - freeable, 0)
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { g in
                    HStack(spacing: 2) {
                        segment(other, of: v.total, width: g.size.width, color: Color.primary.opacity(0.28))
                        ForEach(parts, id: \.0) { c, size in
                            segment(size, of: v.total, width: g.size.width, color: c.tint)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .frame(height: 14)
                HStack(spacing: 16) {
                    legend("Used by other files", color: Color.primary.opacity(0.28), size: other)
                    ForEach(parts, id: \.0) { c, size in
                        legend(c.rawValue, color: c.tint, size: size)
                    }
                    legend("Free", color: Color.primary.opacity(0.07), size: v.available)
                    Spacer(minLength: 0)
                }
                .font(.caption)
            }
        }
    }

    private func segment(_ size: Int64, of total: Int64, width: CGFloat, color: Color) -> some View {
        let w = width * CGFloat(Double(size) / Double(total))
        return Rectangle().fill(color).frame(width: size > 0 ? max(w, 3) : 0)
    }

    private func legend(_ name: String, color: Color, size: Int64) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(name).foregroundStyle(.secondary)
            Text(Fmt.size(size)).monospacedDigit()
        }
        .lineLimit(1)
    }
}

// MARK: - Scan results

private struct ScanSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.revision
        if let root = model.root {
            HStack(alignment: .top, spacing: 16) {
                BiggestFolders(root: root)
                VStack(spacing: 16) {
                    ResultTile(symbol: "hammer.fill", tint: .orange, title: "Build artifacts",
                               value: model.artifacts.reduce(Int64(0)) { $0 + $1.size },
                               caption: "\(model.artifacts.count) rebuildable folders",
                               action: "Review") { model.section = .artifacts }
                    ResultTile(symbol: "doc.fill", tint: .pink, title: "Large files",
                               value: model.bigFiles.reduce(Int64(0)) { $0 + $1.size },
                               caption: "\(model.bigFiles.count) files of \(model.settings.bigFileMB) MB or more",
                               action: "Review") { model.section = .largeFiles }
                }
                .frame(width: 280)
            }
        } else {
            Card {
                HStack(spacing: 14) {
                    IconTile(symbol: "magnifyingglass", tint: .accentColor, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Find what else is using space").font(.headline)
                        Text("Scan a folder to see its biggest folders, build artifacts and large files. Folders are listed \(model.settings.depthDescription.lowercased()) deep; deeper ones are only added up, which keeps scans quick.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 16)
                    Button("Choose Folder…") { model.chooseAndScan() }
                    Button("Scan Home Folder") { model.startScan(path: NSHomeDirectory()) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

private struct BiggestFolders: View {
    @Environment(AppModel.self) private var model
    let root: DirNode

    var body: some View {
        let _ = model.revision
        let top = root.children.filter { !$0.removed }.sorted { $0.size > $1.size }.prefix(8)
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Biggest in \(Fmt.tilde(root.path))").font(.headline)
                    Text(status(root))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Button("Open Explorer") { model.open(root) }
                        .buttonStyle(.link)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)
                VStack(spacing: 4) {
                    ForEach(Array(top)) { d in
                        SizeRow(icon: d.isProtected ? "lock.fill" : "folder.fill",
                                iconColor: d.isProtected ? .secondary : .accentColor,
                                name: d.name, size: d.size, total: root.size,
                                tag: d.artifact?.rawValue, locked: d.unreadable, pending: d.pending,
                                dimmed: d.isProtected || d.unmeasured,
                                onTrash: d.isProtected ? nil : { model.trash(dirs: [d], files: []) })
                            .onTapGesture { model.open(d) }
                    }
                    if top.isEmpty {
                        Text(model.isScanning ? "Scanning…" : "Nothing found")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 60)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
    }

    private func status(_ root: DirNode) -> String {
        let stats = "\(Fmt.files(root.fileCount)), \(Fmt.size(root.size))"
        if model.isScanning { return "Scanning… \(stats) so far" }
        if let s = model.lastScanSeconds { return "\(stats) · scanned in \(Fmt.duration(s))" }
        return stats
    }
}

private struct ResultTile: View {
    let symbol: String
    let tint: Color
    let title: String
    let value: Int64
    let caption: String
    let action: String
    let perform: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    IconTile(symbol: symbol, tint: tint)
                    Text(title).font(.headline)
                    Spacer()
                    Button(action, action: perform)
                        .controlSize(.small)
                }
                Text(Fmt.size(value))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Clean targets

private struct CategorySection: View {
    @Environment(AppModel.self) private var model
    let category: CleanCategory
    @State private var showEmpty = false
    @State private var confirm = false

    private static let emptyBelow: Int64 = 1_000_000

    var body: some View {
        let running = model.runningBundleIDs
        let all = model.targets.filter { $0.category == category }
            .sorted { ($0.size ?? -1, $1.title) > ($1.size ?? -1, $0.title) }
        let isEmpty: (CleanTarget) -> Bool = {
            ($0.size ?? 0) < Self.emptyBelow && $0.unavailable == nil && !$0.blocked
                && $0.size != nil && !model.busyTargets.contains($0.id)
        }
        let shown = showEmpty ? all : all.filter { !isEmpty($0) }
        let hidden = all.count - all.filter { !isEmpty($0) }.count
        let total = all.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        let safe = all.filter { $0.isSafe && $0.canClean(running: running) }
        let safeSize = safe.reduce(Int64(0)) { $0 + ($1.size ?? 0) }

        if !all.isEmpty {
            Card(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        IconTile(symbol: category.symbol, tint: category.tint, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(category.rawValue).font(.title3.bold())
                                Text("\(all.count) found").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(category.blurb)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        Text(Fmt.size(total))
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Button("Clean All…") { confirm = true }
                            .disabled(safe.isEmpty)
                            .help(safe.isEmpty ? "Nothing safe to clean here right now"
                                  : "Cleans \(safe.count) items (\(Fmt.size(safeSize))). Items with a warning sign are left alone.")
                    }
                    .padding(16)
                    Divider()
                    let columns = [GridItem(.flexible(), spacing: 0), GridItem(.flexible(), spacing: 0)]
                    LazyVGrid(columns: columns, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                            TargetRow(target: t, showDivider: i < shown.count - (shown.count % 2 == 0 ? 2 : 1))
                        }
                    }
                    .padding(.vertical, 4)
                    if hidden > 0 {
                        Divider()
                        Button {
                            withAnimation(.snappy) { showEmpty.toggle() }
                        } label: {
                            Label(showEmpty ? "Hide items with nothing to clean"
                                            : "\(hidden) more with nothing to clean",
                                  systemImage: showEmpty ? "chevron.up" : "chevron.down")
                                .font(.callout)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .confirmationDialog("Clean \(safe.count) \(category.rawValue.lowercased()) items (\(Fmt.size(safeSize)))?",
                                isPresented: $confirm) {
                Button("Clean \(Fmt.size(safeSize))", role: .destructive) { model.clean(safe) }
            } message: {
                Text(safe.map { "\($0.title) · \(Fmt.size($0.size ?? 0))" }.joined(separator: "\n")
                     + "\n\nThey're recreated when needed.")
            }
        }
    }
}

private struct TargetRow: View {
    @Environment(AppModel.self) private var model
    let target: CleanTarget
    let showDivider: Bool
    @State private var confirm = false
    @State private var hovering = false
    @State private var showInfo = false

    var body: some View {
        let busy = model.busyTargets.contains(target.id)
        let measuring = model.measuringTargets.contains(target.id)
        let blocker = target.blocker(running: model.runningBundleIDs)
        let canClean = target.canClean(running: model.runningBundleIDs)
        HStack(spacing: 10) {
            IconTile(symbol: target.symbol, tint: target.category.tint, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(target.title).fontWeight(.medium).lineLimit(1)
                    if !target.isSafe {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .help(target.warning ?? "")
                    }
                }
                status(blocker: blocker)
                    .font(.caption)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            sizeLabel(measuring: measuring)
                .frame(minWidth: 64, alignment: .trailing)
            if target.liveMeasure {
                liveButton
            }
            Group {
                if busy {
                    ProgressView().controlSize(.small).frame(width: 56)
                } else {
                    Button("Clear") { confirm = true }
                        .controlSize(.small)
                        .frame(width: 56)
                        .disabled(!canClean)
                        .help(blocker.map { "Quit \($0) before clearing this" } ?? "Delete these files")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(hovering ? Color.primary.opacity(0.035) : .clear)
        .overlay(alignment: .bottom) {
            if showDivider { Divider().padding(.leading, 54) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { showInfo = true }
        .popover(isPresented: $showInfo, arrowEdge: .bottom) { TargetInfo(target: target) }
        .contextMenu {
            if case .folders = target.engine {
                ForEach(target.presentPaths.prefix(CleanTarget.listLimit), id: \.self) { p in
                    Button("Show \(Fmt.tilde(p)) in Finder") { model.reveal(p) }
                }
                Button("Copy Paths") { model.copyPath(target.presentPaths.joined(separator: "\n")) }
                Divider()
            }
            Button("Measure Again") { model.measureTargets(ids: [target.id]) }
            Button("Clear…") { confirm = true }.disabled(!canClean)
        }
        .confirmationDialog("Clear \(Fmt.size(target.size ?? 0)) from \(target.title)?", isPresented: $confirm) {
            Button("Clear", role: .destructive) { model.clean(target) }
        } message: {
            Text(target.confirmText)
        }
    }

    /// Stop while measuring live; measure again after it was stopped.
    @ViewBuilder private var liveButton: some View {
        if model.isLiveMeasuring(target.id) {
            Button {
                model.stopMeasuring(target.id)
            } label: {
                Image(systemName: "stop.circle.fill").symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.borderless)
            .help("Stop measuring and keep the size so far")
        } else if target.partial {
            Button {
                model.measureTargets(ids: [target.id])
            } label: {
                Image(systemName: "arrow.clockwise.circle")
            }
            .buttonStyle(.borderless)
            .help("Measure again, to the end")
        }
    }

    @ViewBuilder private func status(blocker: String?) -> some View {
        if let files = model.liveFileCounts[target.id] {
            Text(files == 0 ? "Measuring… first update in \(Int(AppModel.liveUpdateInterval)) s"
                            : "Measuring… \(Fmt.count(files)) files so far, updates every \(Int(AppModel.liveUpdateInterval)) s")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        } else if target.partial && target.liveMeasure {
            Text("Measuring stopped; at least this much").foregroundStyle(.secondary)
        } else if target.blocked {
            Label("Needs Full Disk Access", systemImage: "lock.fill").foregroundStyle(.secondary)
        } else if let blocker {
            Label("Quit \(blocker) to clear", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
        } else if let u = target.unavailable {
            Text(u).foregroundStyle(.secondary)
        } else if let note = target.note {
            Text(note).foregroundStyle(.secondary)
        } else {
            Text(target.detail).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func sizeLabel(measuring: Bool) -> some View {
        if target.blocked {
            Image(systemName: "lock.fill").foregroundStyle(.tertiary)
        } else if let s = target.size {
            HStack(spacing: 4) {
                if measuring { ProgressView().controlSize(.mini) }
                Text(s == 0 ? "Empty" : (target.partial ? "≥ " : "") + Fmt.size(s))
                    .font(.body.monospacedDigit().weight(s >= 1_000_000_000 ? .semibold : .regular))
                    .foregroundStyle(s == 0 ? .tertiary : (s >= 1_000_000_000 ? .primary : .secondary))
                    .opacity(target.stale ? 0.55 : 1)
            }
            .help(target.stale ? "From the last measurement; updating…"
                  : target.partial ? (target.liveMeasure ? "At least this much; measuring is still running or was stopped."
                                     : "At least this much. It holds so many files that measuring stopped after \(Int(target.measureBudget)) s.") : "")
        } else if measuring {
            ProgressView().controlSize(.small)
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

private struct TargetInfo: View {
    @Environment(AppModel.self) private var model
    let target: CleanTarget

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconTile(symbol: target.symbol, tint: target.category.tint, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(target.title).font(.headline)
                    Text(target.size.map(Fmt.size) ?? "Not measured").foregroundStyle(.secondary)
                }
            }
            Text(target.detail).fixedSize(horizontal: false, vertical: true)
            if let w = target.warning {
                Label(w, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch target.engine {
            case .docker:
                Text("Measured and cleaned with the docker command, so Docker must be running.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .folders:
                let existing = target.presentPaths
                Divider()
                Text(target.deleteItems ? "Items (\(existing.count))" : "Folders")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(existing.prefix(CleanTarget.listLimit), id: \.self) { p in
                    HStack {
                        Text(Fmt.tilde(p))
                            .font(.callout.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Button { model.reveal(p) } label: { Image(systemName: "arrow.right.circle") }
                            .buttonStyle(.borderless)
                            .help("Show in Finder")
                    }
                }
                if existing.count > CleanTarget.listLimit {
                    Text("…and \(existing.count - CleanTarget.listLimit) more")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(width: 400)
    }
}
