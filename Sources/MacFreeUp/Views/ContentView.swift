import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(Updater.self) private var updater

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.section) {
                ForEach(SidebarSection.allCases) { s in
                    SidebarRow(section: s, badge: badge(for: s), selected: model.section == s)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) { SidebarDisk().padding(14) }
        } detail: {
            detail
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        if model.isScanning { ScanStatusPill() } else { ScanMenu() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        SettingsLink { Label("Settings", systemImage: "gearshape") }
                            .help("Settings (⌘,)")
                    }
                }
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search folders & large files")
        .onChange(of: model.searchText) { model.runSearch() }
        .overlay(alignment: .bottom) {
            if let m = model.toast {
                Toast(message: m)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.toast)
        .overlay {
            if model.isDeleting {
                ProgressView("Deleting…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .overlay { UpdateOverlay() }
        .animation(.snappy(duration: 0.25), value: updater.phase)
    }

    private func badge(for s: SidebarSection) -> Int {
        switch s {
        case .artifacts: model.artifacts.count
        case .largeFiles: model.bigFiles.count
        default: 0
        }
    }

    @ViewBuilder private var detail: some View {
        let section = model.section ?? .overview
        let searching = !model.searchText.trimmingCharacters(in: .whitespaces).isEmpty
        if searching && (section == .overview || section == .explorer) {
            SearchResultsView()
        } else {
            switch section {
            case .overview: OverviewView()
            case .explorer: ExplorerView()
            case .artifacts: ArtifactsView()
            case .largeFiles: LargeFilesView()
            }
        }
    }
}

/// A sidebar item that lights up under the pointer, like the selection but fainter.
///
/// The pointer is tracked both on the row's background, which covers the whole highlighted
/// shape, and on the label, so the effect starts as soon as the pointer enters the highlight.
private struct SidebarRow: View {
    let section: SidebarSection
    let badge: Int
    let selected: Bool
    @State private var overLabel = false
    @State private var overRow = false

    private static let hoverOutset = CGSize(width: 12, height: 10)

    var body: some View {
        let hovering = (overLabel || overRow) && !selected
        Label(section.rawValue, systemImage: section.symbol)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Grow the label's pointer area, then take the padding back so the layout doesn't change.
            .padding(.vertical, Self.hoverOutset.height)
            .padding(.horizontal, Self.hoverOutset.width)
            .contentShape(Rectangle())
            .onHover { overLabel = $0 }
            .padding(.vertical, -Self.hoverOutset.height)
            .padding(.horizontal, -Self.hoverOutset.width)
            .badge(badge)
            .listRowBackground(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.08 : 0))
                    .padding(.horizontal, 10)
                    .contentShape(Rectangle())
                    .onHover { overRow = $0 }
                    .animation(.easeOut(duration: 0.12), value: hovering)
            )
            .tag(section)
    }
}

private struct SidebarDisk: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let v = model.volume {
            VStack(alignment: .leading, spacing: 6) {
                UsageBar(fraction: v.usedFraction, tint: UsageBar.color(forUsed: v.usedFraction))
                Text("\(Fmt.size(v.available)) available")
                    .font(.callout.weight(.medium))
                Text("of \(Fmt.size(v.total))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Scan button with a menu for picking the folder and depth.
private struct ScanMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Menu {
            Button("Home Folder") { model.startScan(path: NSHomeDirectory()) }
            Button("Choose Folder…") { model.chooseAndScan() }
            Divider()
            Picker("Folder Depth", selection: $settings.depthLimit) {
                ForEach([1, 2, 3, 4, 5, 6, 8, 10, 12], id: \.self) { d in
                    Text("\(d) level\(d == 1 ? "" : "s")").tag(d)
                }
                Divider()
                Text("No limit").tag(AppSettings.unlimitedDepth)
            }
            Toggle("Measure Deeper Folders", isOn: $settings.measureBeyondLimit)
        } label: {
            Label("Scan \(Fmt.shortName(model.scanRoot))", systemImage: "arrow.clockwise")
        } primaryAction: {
            model.startScan()
        }
        .labelStyle(.titleAndIcon)
        .fixedSize()
        .help("Scan \(Fmt.tilde(model.scanRoot)), listing folders \(model.settings.depthDescription.lowercased()) deep. Use the arrow for other folders and the depth.")
    }
}

/// Compact live status while a scan runs: one line, fixed width, so it fits the toolbar.
private struct ScanStatusPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.75)
                .frame(width: 16, height: 16)
            Text(Fmt.shortName(model.scanRoot))
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 110, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            Text("\(Fmt.count(model.progressFiles)) files · \(Fmt.size(model.progressBytes))")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 138, alignment: .leading)
            Text(Fmt.duration(model.scanElapsed))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
            Button {
                model.cancelScan()
            } label: {
                Image(systemName: "stop.circle.fill")
                    .font(.system(size: 15))
                    .symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.borderless)
            .help("Stop scanning (⌘.)")
        }
        .font(.callout)
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .fixedSize()
        .help("Scanning \(Fmt.tilde(model.scanRoot)), folders \(model.settings.depthDescription.lowercased()) deep")
    }
}

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<ObjectIdentifier>()

    var body: some View {
        let hits = model.searchHits
        VStack(spacing: 0) {
            HStack {
                Text(hits.isEmpty ? "No matches" : "\(hits.count) matches, largest first")
                    .font(.headline)
                Spacer()
                Text("Searches listed folders and files of \(model.settings.bigFileMB) MB or more in \(Fmt.tilde(model.scanRoot))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            if model.root == nil {
                ScanPrompt()
            } else {
                List(hits, selection: $selection) { hit in
                    SearchRow(hit: hit) { trash([hit]) }
                }
                .contextMenu(forSelectionType: ObjectIdentifier.self) { ids in
                    let chosen = hits.filter { ids.contains($0.id) }
                    if chosen.count == 1, case .dir(let d) = chosen[0] {
                        Button("Open in Explorer") { model.open(d) }
                    }
                    Button("Show in Finder") { chosen.forEach { model.reveal($0.path) } }
                    Button("Copy Path") { model.copyPath(chosen.map(\.path).joined(separator: "\n")) }
                    Divider()
                    Button("Move to Trash", role: .destructive) { trash(chosen) }
                } primaryAction: { ids in
                    guard let hit = hits.first(where: { ids.contains($0.id) }) else { return }
                    if case .dir(let d) = hit { model.open(d) } else { model.reveal(hit.path) }
                }
            }
        }
    }

    private func trash(_ hits: [SearchHit]) {
        var dirs: [DirNode] = []
        var files: [FileItem] = []
        for h in hits {
            switch h {
            case .dir(let d): dirs.append(d)
            case .file(let f): files.append(f)
            }
        }
        model.trash(dirs: dirs, files: files)
        selection = []
    }
}

private struct SearchRow: View {
    let hit: SearchHit
    let onTrash: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            if case .dir = hit {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor).frame(width: 18)
            } else {
                Image(systemName: "doc.fill").foregroundStyle(.secondary).frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(hit.name).lineLimit(1)
                Text(Fmt.tilde(hit.parentPath))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(Fmt.size(hit.size)).monospacedDigit()
            RowTrashButton(visible: hovering, action: onTrash)
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
