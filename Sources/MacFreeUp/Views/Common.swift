import SwiftUI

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
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)))
    }
}

struct Toast: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(text).lineLimit(2)
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
        .padding(.bottom, 18)
        .task(id: text) {
            // Only dismiss when the timer runs out; a newer message cancels this task instead.
            do {
                try await Task.sleep(for: .seconds(8))
                dismiss()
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
            Text("Scans run in the background at low priority on \(Scanner.maxThreads) threads, so your Mac stays responsive.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button("Scan Home Folder") { model.startScan(path: NSHomeDirectory()) }
                    .buttonStyle(.borderedProminent)
                Button("Choose Folder…") { model.chooseAndScan() }
            }
            .disabled(model.isScanning)
        }
        .frame(maxWidth: 420)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AccessBanner: View {
    @Environment(AppModel.self) private var model
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            Text("\(count) folder\(count == 1 ? "" : "s") couldn't be read because of macOS privacy protection, so their sizes are missing.")
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Grant Full Disk Access…") { model.openFullDiskAccess() }
        }
        .padding(12)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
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
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            UsageBar(fraction: total > 0 ? Double(size) / Double(total) : 0, height: 5)
                .frame(width: 110)
            Text(Fmt.size(size))
                .monospacedDigit()
                .frame(width: 76, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}
