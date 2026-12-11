import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.section) {
                ForEach(SidebarSection.allCases) { s in
                    Label(s.rawValue, systemImage: s.symbol)
                        .badge(s == .artifacts ? model.artifacts.count : 0)
                        .tag(s)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) { SidebarDisk().padding(14) }
        } detail: {
            detail
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { ScanControls() }
                }
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search folders & large files")
        .onChange(of: model.searchText) { model.runSearch() }
        .overlay(alignment: .bottom) {
            if let m = model.message {
                Toast(text: m) { model.message = nil }
            }
        }
        .overlay {
            if model.isDeleting {
                ProgressView("Deleting…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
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

private struct ScanControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isScanning {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("\(Fmt.files(model.progressFiles)) · \(Fmt.size(model.progressBytes))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button {
                    model.cancelScan()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .help("Stop scanning")
            }
        } else {
            Menu {
                Button("Home Folder") { model.startScan(path: NSHomeDirectory()) }
                Button("Choose Folder…") { model.chooseAndScan() }
            } label: {
                Label("Scan \(Fmt.shortName(model.scanRoot))", systemImage: "arrow.clockwise")
            } primaryAction: {
                model.startScan()
            }
            .labelStyle(.titleAndIcon)
            .help("Click to scan \(Fmt.tilde(model.scanRoot)); use the arrow to pick another folder")
        }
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
                Text("Searches folders and files of 50 MB or more in \(Fmt.tilde(model.scanRoot))")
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
                    HStack(spacing: 10) {
                        Image(systemName: icon(hit)).foregroundStyle(color(hit)).frame(width: 18)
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
                    }
                    .padding(.vertical, 1)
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

    private func icon(_ h: SearchHit) -> String {
        if case .dir = h { return "folder.fill" } else { return "doc.fill" }
    }
    private func color(_ h: SearchHit) -> Color {
        if case .dir = h { return .accentColor } else { return .secondary }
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
