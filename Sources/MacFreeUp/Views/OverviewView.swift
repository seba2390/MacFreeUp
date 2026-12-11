import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.revision
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                DiskHeader()

                if model.unreadableCount > 0 {
                    AccessBanner(count: model.unreadableCount)
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Quick clean").font(.title3.bold())
                            Text("Caches and leftovers that apps and tools recreate on their own.")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            model.measureTargets()
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                        ForEach(model.targets.sorted { ($0.size ?? 0) > ($1.size ?? 0) }) { t in
                            TargetCard(target: t)
                        }
                    }
                }

                if let root = model.root {
                    BiggestFolders(root: root)
                    if !model.artifacts.isEmpty { ArtifactsTeaser() }
                } else {
                    Card { ScanPrompt().frame(height: 220) }
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct DiskHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.revision
        VStack(alignment: .leading, spacing: 10) {
            if let v = model.volume {
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.size(v.available)).font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("available").font(.title3).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Fmt.size(v.used)) used of \(Fmt.size(v.total))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                UsageBar(fraction: v.usedFraction, tint: UsageBar.color(forUsed: v.usedFraction), height: 12)
            }
            if let root = model.root {
                let stats = "\(Fmt.files(root.fileCount)), \(Fmt.size(root.size))"
                if model.isScanning {
                    Text("Scanning \(Fmt.tilde(root.path))… \(stats) so far")
                        .font(.callout).foregroundStyle(.secondary)
                } else if let secs = model.lastScanSeconds {
                    Text("Scanned \(Fmt.tilde(root.path)) in \(String(format: "%.1f", secs)) s: \(stats)")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct TargetCard: View {
    @Environment(AppModel.self) private var model
    let target: CleanTarget
    @State private var confirm = false

    var body: some View {
        let busy = model.busyTargets.contains(target.id)
        let _ = model.runningAppsRevision
        let blocker = target.runningBlocker
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: target.symbol)
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 24)
                    Text(target.title).font(.headline)
                    Spacer()
                    sizeLabel
                }
                Text(target.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack {
                    if target.blocked {
                        Button("Needs Full Disk Access…") { model.openFullDiskAccess() }
                            .buttonStyle(.link)
                            .font(.caption)
                    } else if let blocker {
                        Label("Quit \(blocker) first", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if let note = target.note {
                        Label(note, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Clean…") { confirm = true }
                            .disabled((target.size ?? 0) < 1_000_000 || target.blocked || blocker != nil)
                            .help(blocker.map { "Quit \($0) before cleaning this" } ?? "")
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        }
        .confirmationDialog("Delete \(Fmt.size(target.size ?? 0)) of \(target.title.lowercased())?",
                            isPresented: $confirm) {
            Button("Delete", role: .destructive) { model.clean(target) }
        } message: {
            Text((target.olderThanDays == nil
                    ? "The contents of these folders are deleted permanently:\n"
                    : "Old files in these folders are deleted permanently:\n")
                 + target.existingPaths.map(Fmt.tilde).joined(separator: "\n")
                 + "\n\n" + (target.warning ?? "They're recreated when needed."))
        }
    }

    @ViewBuilder private var sizeLabel: some View {
        if target.blocked {
            Image(systemName: "lock.fill").foregroundStyle(.secondary)
        } else if let s = target.size {
            Text(s == 0 ? "Empty" : Fmt.size(s))
                .font(.headline.monospacedDigit())
                .foregroundStyle(s > 1_000_000_000 ? .primary : .secondary)
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

private struct BiggestFolders: View {
    @Environment(AppModel.self) private var model
    let root: DirNode

    var body: some View {
        let _ = model.revision
        let top = root.children.sorted { $0.size > $1.size }.prefix(10)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Biggest folders in \(Fmt.tilde(root.path))").font(.title3.bold())
                Spacer()
                Button("Open Explorer") { model.open(root) }.buttonStyle(.link)
            }
            Card {
                VStack(spacing: 6) {
                    ForEach(Array(top)) { d in
                        SizeRow(icon: "folder.fill", name: d.name, size: d.size, total: root.size,
                                tag: d.artifact?.rawValue, locked: d.unreadable, pending: d.pending)
                            .onTapGesture { model.open(d) }
                    }
                }
            }
        }
    }
}

private struct ArtifactsTeaser: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.revision
        let total = model.artifacts.reduce(Int64(0)) { $0 + $1.size }
        Card {
            HStack(spacing: 14) {
                Image(systemName: "hammer.fill").font(.title2).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Fmt.size(total)) in \(model.artifacts.count) rebuildable build folders")
                        .font(.headline)
                    Text("Rust target, node_modules, Python venvs and similar. Their projects recreate them on the next build.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Review") { model.section = .artifacts }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
