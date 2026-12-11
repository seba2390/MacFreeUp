import SwiftUI

struct ArtifactsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<DirNode.ID>()
    @State private var sortOrder = [KeyPathComparator(\DirNode.size, order: .reverse)]
    @State private var minAgeDays = 0
    @State private var confirm = false

    private var rows: [DirNode] {
        let cutoff = Date().addingTimeInterval(-Double(minAgeDays) * 86_400)
        let needle = Array(model.searchText.trimmingCharacters(in: .whitespaces).lowercased().utf8)
        return model.artifacts
            .filter { !$0.removed && (minAgeDays == 0 || $0.lastActivity < cutoff) && nameMatches($0.projectPath, needle) }
            .sorted(using: sortOrder)
    }

    var body: some View {
        let _ = model.revision
        let rows = rows
        let selected = rows.filter { selection.contains($0.id) }
        let selectedSize = selected.reduce(Int64(0)) { $0 + $1.size }

        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Build Artifacts").font(.title2.bold())
                    Text("Folders build tools recreate on their own: node_modules, Rust and Maven target, Python venvs, Gradle build, Pods, .next, Swift .build, DerivedData and more.")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Picker("Unused for", selection: $minAgeDays) {
                    Text("Any time").tag(0)
                    Text("7+ days").tag(7)
                    Text("30+ days").tag(30)
                    Text("90+ days").tag(90)
                }
                .fixedSize()
            }
            .padding(16)

            if model.root == nil {
                ScanPrompt()
            } else if rows.isEmpty {
                let filteredOut = !model.artifacts.isEmpty
                ContentUnavailableView(model.isScanning ? "Still scanning…"
                                           : filteredOut ? "Nothing matches" : "No build artifacts found",
                                       systemImage: "hammer",
                                       description: Text(filteredOut
                                           ? "Try a shorter “Unused for” period or clear the search."
                                           : "Scan a folder with projects in it, such as ~/GitHub."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Project", value: \.projectName) { d in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(d.projectName).fontWeight(.medium)
                            Text(Fmt.tilde(d.projectPath))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    TableColumn("Kind", value: \.kindName) { d in Tag(text: d.kindName) }
                        .width(min: 90, ideal: 130)
                    TableColumn("Last activity", value: \.lastActivity) { d in Text(Fmt.ago(d.lastActivity)) }
                        .width(min: 90, ideal: 130)
                    TableColumn("Size", value: \.size) { d in
                        HStack(spacing: 4) {
                            Text(Fmt.size(d.size)).monospacedDigit()
                            if d.pending { ProgressView().controlSize(.mini) }
                        }
                    }
                    .width(min: 70, ideal: 90)
                    TableColumn("") { d in
                        Button {
                            selection = [d.id]
                            confirm = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Delete this folder…")
                    }
                    .width(28)
                }
                .contextMenu(forSelectionType: DirNode.ID.self) { ids in
                    let chosen = rows.filter { ids.contains($0.id) }
                    Button("Show in Finder") { chosen.forEach { model.reveal($0.path) } }
                    Button("Copy Path") { model.copyPath(chosen.map(\.path).joined(separator: "\n")) }
                    Divider()
                    Button("Delete…", role: .destructive) {
                        selection = Set(chosen.map(\.id))
                        confirm = true
                    }
                }
            }

            Divider()
            HStack {
                Text("\(rows.count) folders · \(Fmt.size(rows.reduce(Int64(0)) { $0 + $1.size }))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                if !selected.isEmpty {
                    Text("\(selected.count) selected · \(Fmt.size(selectedSize))").monospacedDigit()
                }
                Button("Select All") { selection = Set(rows.map(\.id)) }
                    .disabled(rows.isEmpty)
                Button("Delete Selected…", role: .destructive) { confirm = true }
                    .disabled(selected.isEmpty)
                    .keyboardShortcut(.delete, modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .confirmationDialog("Delete \(selected.count) build folder\(selected.count == 1 ? "" : "s") (\(Fmt.size(selectedSize)))?",
                            isPresented: $confirm) {
            Button("Delete", role: .destructive) {
                model.deletePermanently(selected)
                selection = []
            }
        } message: {
            Text("They're deleted permanently, not moved to the Trash. Each project's build tool recreates them on the next build, which can take a while.")
        }
    }
}
