import SwiftUI

struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<FileItem.ID>()
    @State private var sortOrder = [KeyPathComparator(\FileItem.size, order: .reverse)]

    private var rows: [FileItem] {
        let needle = Array(model.searchText.trimmingCharacters(in: .whitespaces).lowercased().utf8)
        return model.bigFiles
            .filter { !$0.removed && nameMatches($0.name, needle) }
            .sorted(using: sortOrder)
    }

    var body: some View {
        let _ = model.revision
        let rows = rows
        let selected = rows.filter { selection.contains($0.id) }
        let selectedSize = selected.reduce(Int64(0)) { $0 + $1.size }

        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Large Files").font(.title2.bold())
                    Text("Every file of \(model.settings.bigFileMB) MB or more in \(Fmt.tilde(model.scanRoot)), including ones below the folder depth limit.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)

            if model.root == nil {
                ScanPrompt()
            } else if rows.isEmpty {
                ContentUnavailableView(model.isScanning ? "Still scanning…" : "No files of \(model.settings.bigFileMB) MB or more",
                                       systemImage: "doc")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name) { f in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.name).lineLimit(1).truncationMode(.middle)
                            Text(Fmt.tilde(f.folderPath))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    TableColumn("Modified", value: \.mtime) { f in Text(Fmt.ago(f.mtime)) }
                        .width(min: 90, ideal: 130)
                    TableColumn("Size", value: \.size) { f in Text(Fmt.size(f.size)).monospacedDigit() }
                        .width(min: 70, ideal: 90)
                    TableColumn("") { f in
                        Button {
                            model.trash(dirs: [], files: [f])
                            selection.remove(f.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Move to Trash")
                    }
                    .width(28)
                }
                .contextMenu(forSelectionType: FileItem.ID.self) { ids in
                    let chosen = rows.filter { ids.contains($0.id) }
                    Button("Show in Finder") { chosen.forEach { model.reveal($0.path) } }
                    Button("Copy Path") { model.copyPath(chosen.map(\.path).joined(separator: "\n")) }
                    Divider()
                    Button("Move to Trash", role: .destructive) {
                        model.trash(dirs: [], files: chosen)
                        selection = []
                    }
                } primaryAction: { ids in
                    rows.filter { ids.contains($0.id) }.forEach { model.reveal($0.path) }
                }
            }

            Divider()
            HStack {
                Text("\(Fmt.files(rows.count)) · \(Fmt.size(rows.reduce(Int64(0)) { $0 + $1.size }))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                if !selected.isEmpty {
                    Text("\(selected.count) selected · \(Fmt.size(selectedSize))").monospacedDigit()
                }
                Button("Move to Trash") {
                    model.trash(dirs: [], files: selected)
                    selection = []
                }
                .disabled(selected.isEmpty)
                .keyboardShortcut(.delete, modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}
