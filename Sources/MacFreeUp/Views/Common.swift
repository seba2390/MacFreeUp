import SwiftUI

extension CleanCategory {
    var tint: Color {
        switch self {
        case .developer: .blue
        case .ai: .purple
        case .misc: .orange
        case .leftovers: .brown
        case .system: .teal
        }
    }
}

struct UsageBar: View {
    var fraction: Double
    var tint: Color = .accentColor
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(tint)
                    .frame(width: fraction > 0 ? max(2, g.size.width * min(max(fraction, 0), 1)) : 0)
            }
        }
        .frame(height: height)
    }

    static func color(forUsed fraction: Double) -> Color {
        fraction > 0.9 ? .red : fraction > 0.75 ? .orange : .accentColor
    }
}

struct Tag: View {
    let text: String
    var color: Color = .orange

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

/// A rounded tile with a symbol, like System Settings uses.
struct IconTile: View {
    let symbol: String
    var tint: Color = .accentColor
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        // The shadow belongs to the background shape only: a shadow on the whole card would
        // render all of its contents off-screen again on every scrolled frame.
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.04), radius: 3, y: 1)
            }
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

struct Toast: View {
    @Environment(AppModel.self) private var model
    let message: ToastMessage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(message.text).lineLimit(2)
            if message.canUndo {
                Button("Undo") { model.undoTrash() }
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
            }
            Button { model.toast = nil } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .padding(.bottom, 18)
        .task(id: message.id) {
            // Only dismiss when the timer runs out; a newer message cancels this task instead.
            do {
                try await Task.sleep(for: .seconds(message.canUndo ? 12 : 8))
                if model.toast?.id == message.id { model.toast = nil }
            } catch {}
        }
    }
}

struct ScanPrompt: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "magnifyingglass.circle")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text("Scan a folder to see what's using space")
                .font(.title3.weight(.semibold))
            Text("Lists folders \(model.settings.depthDescription.lowercased()) deep; anything deeper is only added up. Change this in Settings (⌘,).")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button("Scan Home Folder") { model.startScan(path: NSHomeDirectory()) }
                    .buttonStyle(.borderedProminent)
                Button("Choose Folder…") { model.chooseAndScan() }
            }
            .disabled(model.isScanning)
        }
        .frame(maxWidth: 440)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Explains folders the scan left out because of macOS privacy protection.
struct AccessBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let skipped = model.protectedCount
        let unreadable = model.unreadableCount
        if !model.hasFullDiskAccess && (skipped > 0 || unreadable > 0) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(skipped > 0
                         ? "Skipped \(skipped) folder\(skipped == 1 ? "" : "s") macOS would ask permission for"
                         : "\(unreadable) folder\(unreadable == 1 ? "" : "s") couldn't be read")
                        .fontWeight(.semibold)
                    Text("Desktop, Documents, Downloads and other apps' data are protected. Grant Full Disk Access once to include everything without prompts.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if skipped > 0 {
                    Button("Ask Each Time") { model.includeProtectedAndRescan() }
                        .help("Scan again including those folders; macOS asks for each kind of folder")
                }
                Button("Grant Full Disk Access…") { model.openFullDiskAccess() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// A trash button that shows while the row is hovered.
struct RowTrashButton: View {
    let visible: Bool
    var help = "Move to Trash"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(help)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }
}

/// A row with icon, name, proportional bar and size; used in the overview and explorer.
struct SizeRow: View {
    let icon: String
    var iconColor: Color = .accentColor
    let name: String
    let size: Int64
    let total: Int64
    var tag: String? = nil
    var detail: String? = nil
    var locked = false
    var pending = false
    var dimmed = false
    var onTrash: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(iconColor)
                .frame(width: 18)
            Text(name).lineLimit(1).truncationMode(.middle)
            if let tag { Tag(text: tag) }
            if locked {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                    .help("macOS didn't allow reading this folder")
            }
            if pending { ProgressView().controlSize(.mini) }
            Spacer(minLength: 12)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            UsageBar(fraction: total > 0 ? Double(size) / Double(total) : 0, height: 5)
                .frame(width: 100)
            Text(dimmed ? "—" : Fmt.size(size))
                .monospacedDigit()
                .frame(width: 76, alignment: .trailing)
            if let onTrash {
                RowTrashButton(visible: hovering, action: onTrash)
            }
        }
        .foregroundStyle(dimmed ? .secondary : .primary)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
