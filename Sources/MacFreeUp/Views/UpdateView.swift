import SwiftUI

/// The update prompt and the what's-new card, over the blurred window.
struct UpdateOverlay: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        if updater.phase != .idle {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(0.12))
                    .ignoresSafeArea()
                    .onTapGesture {}   // the window behind can't be used meanwhile
                card
                    .frame(width: 520)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)).shadow(color: .black.opacity(0.25), radius: 30, y: 10))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder private var card: some View {
        switch updater.phase {
        case .idle:
            EmptyView()
        case .available(let release):
            Prompt(symbol: "arrow.down.circle.fill", title: "MacFreeUp \(release.version) is available",
                   subtitle: "You have \(Updater.currentVersion).", notes: release.notes) {
                Button("Skip This Version") { updater.skip(release) }
                Spacer()
                Button("Later") { updater.later() }
                    .keyboardShortcut(.cancelAction)
                Button("Update") { updater.install(release) }
                    .keyboardShortcut(.defaultAction)
            }
        case .installing(let release, let step, let progress):
            VStack(alignment: .leading, spacing: 14) {
                Header(symbol: "arrow.down.circle.fill", title: "Updating to MacFreeUp \(release.version)", subtitle: step)
                if let progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                Text("MacFreeUp restarts by itself when the update is in place.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(24)
        case .failed(let release, let message):
            Prompt(symbol: "exclamationmark.triangle.fill", title: release.version.isEmpty ? "Couldn't check for updates" : "The update didn't finish",
                   subtitle: release.version.isEmpty ? nil : "MacFreeUp \(Updater.currentVersion) is still installed.", notes: message, markdown: false) {
                Button("Open Releases Page") { NSWorkspace.shared.open(release.page) }
                Spacer()
                if !release.version.isEmpty {
                    Button("Try Again") { updater.install(release) }
                }
                Button("Close") { updater.dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        case .upToDate:
            Prompt(symbol: "checkmark.circle.fill", title: "MacFreeUp is up to date",
                   subtitle: "Version \(Updater.currentVersion) is the latest.", notes: nil) {
                Spacer()
                Button("OK") { updater.dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        case .whatsNew(let from, let notes):
            Prompt(symbol: "sparkles", title: "What's new in MacFreeUp \(Updater.currentVersion)",
                   subtitle: "Updated from \(from).", notes: notes) {
                Button("All Releases") { NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repo)/releases")!) }
                Spacer()
                Button("Continue") { updater.dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct Header: View {
    var symbol: String
    var title: String
    var subtitle: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white, .tint)
                        .background(Circle().fill(.background).padding(2))
                        .offset(x: 4, y: 4)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold))
                if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
            }
        }
    }
}

private struct Prompt<Buttons: View>: View {
    var symbol: String
    var title: String
    var subtitle: String?
    var notes: String?
    var markdown = true
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Header(symbol: symbol, title: title, subtitle: subtitle)
            if let notes, !notes.isEmpty {
                ScrollView {
                    Group {
                        if markdown { MarkdownNotes(text: notes) } else { Text(notes).textSelection(.enabled) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
                .frame(maxHeight: 320)
                .fixedSize(horizontal: false, vertical: true)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            }
            HStack { buttons }
                .controlSize(.large)
        }
        .padding(24)
    }
}

/// Changelog-style markdown: `##`/`###` headings, `-` bullets (with indented continuation
/// lines) and paragraphs; inline bold, code and links.
struct MarkdownNotes: View {
    var text: String

    enum Block: Hashable {
        case heading(String, level: Int)
        case bullet(String)
        case paragraph(String)
    }

    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var current: Block?
        func flush() { if let c = current { blocks.append(c) }; current = nil }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                flush()
                let level = line.prefix { $0 == "#" }.count
                blocks.append(.heading(String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces), level: level))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                current = .bullet(String(line.dropFirst(2)))
            } else {
                switch current {
                case .bullet(let s): current = .bullet(s + " " + line)
                case .paragraph(let s): current = .paragraph(s + " " + line)
                default: current = .paragraph(line)
                }
            }
        }
        flush()
        return blocks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { i, block in
                switch block {
                case .heading(let s, let level):
                    Text(inline(s))
                        .font(level <= 2 ? .headline : .subheadline.weight(.semibold))
                        .foregroundStyle(level <= 2 ? .primary : .secondary)
                        .padding(.top, i == 0 ? 0 : (level <= 2 ? 8 : 2))
                case .bullet(let s):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(inline(s)).fixedSize(horizontal: false, vertical: true)
                    }
                case .paragraph(let s):
                    Text(inline(s)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
