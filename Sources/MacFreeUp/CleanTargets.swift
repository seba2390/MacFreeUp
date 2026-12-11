import AppKit

/// A known location whose contents can be deleted safely because the owning app or tool
/// recreates them when needed (or, for `olderThanDays` targets, old history the user opts to drop).
struct CleanTarget: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let paths: [String]
    var note: String? = nil
    /// Only files last modified more than this many days ago are deleted; folders stay.
    var olderThanDays: Int? = nil
    /// Cleaning is disabled while any of these apps (bundle IDs) is running.
    var quitFirst: [String] = []
    var quitName: String? = nil
    /// Replaces the default "recreated when needed" line in the confirmation.
    var warning: String? = nil
    var size: Int64? = nil
    var blocked = false

    var existingPaths: [String] { paths.filter { FileManager.default.fileExists(atPath: $0) } }

    var cutoff: Date? {
        olderThanDays.map { Date().addingTimeInterval(-Double($0) * 86_400) }
    }

    /// Name of a blocking app that is running right now, if any.
    var runningBlocker: String? {
        let running = quitFirst.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        return running ? (quitName ?? "the app") : nil
    }

    static func defaults() -> [CleanTarget] {
        let h = NSHomeDirectory()
        let caches = h + "/Library/Caches"
        let support = h + "/Library/Application Support"
        let updaterLeftovers = ((try? FileManager.default.contentsOfDirectory(atPath: caches)) ?? [])
            .filter { $0.hasSuffix(".ShipIt") }
            .map { caches + "/" + $0 }

        return [
            CleanTarget(id: "trash", title: "Trash",
                        detail: "Files you have already moved to the Trash.",
                        symbol: "trash", paths: [h + "/.Trash"], note: "Can't be undone"),
            CleanTarget(id: "xcode", title: "Xcode build data",
                        detail: "DerivedData, device support files and simulator caches. Xcode rebuilds them.",
                        symbol: "hammer",
                        paths: [h + "/Library/Developer/Xcode/DerivedData",
                                h + "/Library/Developer/Xcode/iOS DeviceSupport",
                                h + "/Library/Developer/CoreSimulator/Caches"],
                        quitFirst: ["com.apple.dt.Xcode"], quitName: "Xcode"),
            CleanTarget(id: "bazel", title: "Bazel caches",
                        detail: "Downloaded dependencies, build outputs and sandboxes, plus Bazel versions fetched by Bazelisk. Rebuilt on the next build.",
                        symbol: "square.stack.3d.up",
                        paths: [caches + "/bazel", caches + "/bazelisk", "/private/var/tmp/_bazel_" + NSUserName()],
                        note: "Run `bazel shutdown` first"),
            CleanTarget(id: "python", title: "Python package caches",
                        detail: "Packages downloaded by uv and pip. Re-downloaded on the next install.",
                        symbol: "shippingbox",
                        paths: [h + "/.cache/uv", caches + "/pip", h + "/.cache/pip"]),
            CleanTarget(id: "js", title: "JavaScript package caches",
                        detail: "npm, Yarn, pnpm and Bun download caches.",
                        symbol: "shippingbox",
                        paths: [h + "/.npm/_cacache", caches + "/Yarn", h + "/Library/pnpm/store",
                                h + "/.bun/install/cache"]),
            CleanTarget(id: "cargo", title: "Cargo download cache",
                        detail: "Downloaded crates and their unpacked sources. Cargo fetches them again when needed.",
                        symbol: "shippingbox",
                        paths: [h + "/.cargo/registry/cache", h + "/.cargo/registry/src"]),
            CleanTarget(id: "brew", title: "Homebrew downloads",
                        detail: "Installer files Homebrew keeps after installing packages.",
                        symbol: "mug", paths: [caches + "/Homebrew"]),
            CleanTarget(id: "go", title: "Go build cache",
                        detail: "Compiled Go packages. Rebuilt on the next build.",
                        symbol: "cube", paths: [caches + "/go-build"]),
            CleanTarget(id: "playwright", title: "Playwright browsers",
                        detail: "Browsers used for automated tests. Run `playwright install` to get them back.",
                        symbol: "theatermasks", paths: [caches + "/ms-playwright"]),
            CleanTarget(id: "claude-vm", title: "Claude Cowork VM image",
                        detail: "The Linux disk image Claude's Cowork mode runs in. Downloaded again the next time you use Cowork.",
                        symbol: "cpu",
                        paths: [support + "/Claude/vm_bundles"],
                        quitFirst: ["com.anthropic.claudefordesktop"], quitName: "Claude",
                        warning: "Claude downloads the VM image again (about 1.4 GB) the next time you use Cowork. Files inside the VM's own session disk are lost."),
            CleanTarget(id: "ai-sessions", title: "Old AI coding sessions",
                        detail: "Claude Code and Codex conversation logs older than 30 days. This is history, not a cache.",
                        symbol: "bubble.left.and.text.bubble.right",
                        paths: [h + "/.claude/projects", h + "/.codex/sessions", h + "/.codex/archived_sessions"],
                        note: "Old sessions can't be resumed",
                        olderThanDays: 30,
                        warning: "Only conversation logs last changed more than 30 days ago are deleted. You won't be able to resume or search those sessions afterwards."),
            CleanTarget(id: "browsers", title: "Browser caches",
                        detail: "Cached web content from Brave, Chrome, Edge and Firefox.",
                        symbol: "globe",
                        paths: [caches + "/BraveSoftware", caches + "/Google", caches + "/Microsoft Edge",
                                caches + "/Firefox"],
                        quitFirst: ["com.brave.Browser", "com.google.Chrome", "com.microsoft.edgemac", "org.mozilla.firefox"],
                        quitName: "your browsers"),
            CleanTarget(id: "updaters", title: "App update leftovers",
                        detail: "Old installers left behind by apps that update themselves.",
                        symbol: "arrow.down.app", paths: updaterLeftovers),
            CleanTarget(id: "logs", title: "Logs",
                        detail: "Diagnostic logs written by apps.",
                        symbol: "doc.plaintext", paths: [h + "/Library/Logs"]),
        ]
    }

    static func measure(_ target: CleanTarget) -> (bytes: Int64, blocked: Bool) {
        var total: Int64 = 0
        var blocked = false
        for p in target.paths {
            let r = Walker.quickSize(p, olderThan: target.cutoff)
            total += r.bytes
            if !r.readable { blocked = true }
        }
        return (total, blocked)
    }

    /// Deletes this target's contents. Returns how many items could not be removed.
    static func clean(_ target: CleanTarget) -> Int {
        let fm = FileManager.default
        var failed = 0
        for p in target.paths {
            if let cutoff = target.cutoff {
                guard let e = fm.enumerator(at: URL(fileURLWithPath: p),
                                            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]) else { continue }
                for case let url as URL in e {
                    guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                          v.isRegularFile == true, let m = v.contentModificationDate, m < cutoff else { continue }
                    do { try fm.removeItem(at: url) } catch { failed += 1 }
                }
            } else {
                guard let items = try? fm.contentsOfDirectory(atPath: p) else { continue }
                for item in items {
                    do { try forceRemove(p + "/" + item) } catch { failed += 1 }
                }
            }
        }
        return failed
    }

    /// Removes a file or folder, first making read-only folders writable if needed
    /// (Bazel and Go mark their output trees read-only).
    static func forceRemove(_ path: String) throws {
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            let chmod = Process()
            chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
            chmod.arguments = ["-R", "u+w", path]
            chmod.standardError = FileHandle.nullDevice
            try? chmod.run()
            chmod.waitUntilExit()
            try FileManager.default.removeItem(atPath: path)
        }
    }
}
