import AppKit

enum CleanCategory: String, CaseIterable, Identifiable {
    case developer = "Developer tools"
    case ai = "AI tools"
    case misc = "Miscellaneous"
    case leftovers = "Leftovers of removed apps"
    case system = "System & apps"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .developer: "hammer.fill"
        case .ai: "sparkles"
        case .misc: "tray.full.fill"
        case .leftovers: "app.dashed"
        case .system: "macwindow"
        }
    }
    var blurb: String {
        switch self {
        case .developer: "Package downloads, build caches and tool leftovers. Tools fetch or rebuild them when needed."
        case .ai: "Caches, logs, old sessions and downloaded models from AI apps and coding agents."
        case .misc: "Files that quietly pile up: download leftovers, installers, screenshots and old backups."
        case .leftovers: "Settings, caches and data that deleted apps and tools left in your Library, one row per app."
        case .system: "Trash, logs, browser and app caches."
        }
    }
}

/// How a target is measured and cleaned when it isn't a set of folders.
enum TargetEngine {
    case folders
    /// Docker objects, through the `docker` CLI (its disk image lives in a protected container).
    case docker(DockerScope)
}

enum DockerScope { case images, volumes }

/// A known location whose contents can be deleted safely because the owning app or tool
/// recreates them when needed (or, for `olderThanDays` targets, old history the user opts to drop).
struct CleanTarget: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let category: CleanCategory
    var paths: [String] = []
    var note: String? = nil
    /// Only files last modified more than this many days ago are deleted; folders stay.
    var olderThanDays: Int? = nil
    /// Cleaning is disabled while any of these apps (bundle IDs) is running.
    var quitFirst: [String] = []
    var quitName: String? = nil
    /// Replaces the default "recreated when needed" line in the confirmation. Targets with a
    /// warning aren't part of "Clean all".
    var warning: String? = nil
    var engine: TargetEngine = .folders
    /// Seconds to spend measuring before showing a lower bound (folders with millions of files).
    var measureBudget: TimeInterval = 30
    /// Measured with no time limit, showing the running total every few seconds, and stoppable.
    var liveMeasure = false
    /// `paths` are the items to delete themselves (files or bundles), not folders to empty.
    var deleteItems = false

    // Measured state
    var size: Int64? = nil
    var blocked = false
    /// Why it couldn't be measured, e.g. "Docker isn't running".
    var unavailable: String? = nil
    /// `size` comes from the previous launch and is being re-measured.
    var stale = false
    /// Measuring stopped at `measureBudget`: `size` is a lower bound.
    var partial = false

    /// Checks the disk: use for cleaning and measuring, off the main thread.
    var existingPaths: [String] { paths.filter { FileManager.default.fileExists(atPath: $0) } }
    /// `existingPaths` as of the last measurement, for the UI, which mustn't touch the disk
    /// while it draws.
    var presentPaths: [String] = []

    var isInstalled: Bool {
        switch engine {
        case .folders: !existingPaths.isEmpty
        case .docker: Tools.find("docker") != nil
        }
    }

    /// Included in "Clean all": recreated automatically, nothing personal lost.
    var isSafe: Bool { warning == nil }

    var cutoff: Date? {
        olderThanDays.map { Date().addingTimeInterval(-Double($0) * 86_400) }
    }

    /// Name of a blocking app among `running` (bundle IDs of running apps), if any.
    func blocker(running: Set<String>) -> String? {
        quitFirst.contains(where: running.contains) ? (quitName ?? "the app") : nil
    }

    func canClean(running: Set<String>) -> Bool {
        (size ?? 0) > 0 && !blocked && unavailable == nil && blocker(running: running) == nil
    }

    var confirmText: String {
        switch engine {
        case .docker(.images):
            return "Runs `docker system prune --all --force`: removes stopped containers, unused networks, images no container uses, and the build cache.\n\nImages are downloaded again when needed."
        case .docker(.volumes):
            return "Runs `docker volume prune --all --force`: removes every volume no container uses.\n\n" + (warning ?? "")
        case .folders:
            let existing = presentPaths
            let shown = existing.prefix(Self.listLimit).map(Fmt.tilde)
            var list = shown.joined(separator: "\n")
            if existing.count > shown.count { list += "\n…and \(existing.count - shown.count) more" }
            let head = deleteItems
                ? (existing.count == 1 ? "This item is deleted permanently:\n" : "These \(existing.count) items are deleted permanently:\n")
                : olderThanDays == nil
                    ? "The contents of these folders are deleted permanently:\n"
                    : "Files older than \(olderThanDays!) days in these folders are deleted permanently:\n"
            return head + list + "\n\n" + (warning ?? "They're recreated when needed.")
        }
    }

    /// Most paths listed in a confirmation or info popover.
    static let listLimit = 12

    // MARK: Measuring & cleaning

    struct Measurement {
        var bytes: Int64 = 0
        var blocked = false
        var unavailable: String?
        /// Stopped at the time budget; `bytes` is a lower bound.
        var partial = false
        /// The target's paths that exist, when this measurement checked.
        var present: [String]?
    }

    static func measure(_ target: CleanTarget) -> Measurement {
        switch target.engine {
        case .docker(let scope):
            switch Docker.reclaimable(scope) {
            case .success(let b): return Measurement(bytes: b)
            case .failure(let e): return Measurement(unavailable: e.message)
            }
        case .folders:
            var m = Measurement(present: target.existingPaths)
            let deadline = Date().addingTimeInterval(target.measureBudget)
            // The paths are measured side by side, sharing one time budget.
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: target.paths.count) { i in
                let p = target.paths[i]
                let budget = max(deadline.timeIntervalSinceNow, 0.5)
                let r: (bytes: Int64, readable: Bool, complete: Bool)
                if let cutoff = target.cutoff {
                    let x = BulkDir.size(p, olderThan: cutoff)
                    r = (x.bytes, x.readable, true)
                } else {
                    r = Scanner.measure(p, threads: 4, budget: budget)
                }
                lock.lock()
                m.bytes += r.bytes
                if !r.readable { m.blocked = true }
                if !r.complete { m.partial = true }
                lock.unlock()
            }
            return m
        }
    }

    /// Deletes this target's contents. Returns how many items could not be removed.
    static func clean(_ target: CleanTarget) -> Int {
        switch target.engine {
        case .docker(let scope):
            return Docker.prune(scope) ? 0 : 1
        case .folders:
            break
        }
        let fm = FileManager.default
        var failed = 0
        for p in target.paths {
            if target.deleteItems {
                guard fm.fileExists(atPath: p) else { continue }
                do { try forceRemove(p) } catch { failed += 1 }
            } else if let cutoff = target.cutoff {
                guard let e = fm.enumerator(at: URL(fileURLWithPath: p),
                                            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]) else { continue }
                var emptied: [URL] = []
                for case let url as URL in e {
                    guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]) else { continue }
                    if v.isDirectory == true { emptied.append(url); continue }
                    if v.isRegularFile != true { continue }
                    guard let m = v.contentModificationDate, m < cutoff else { continue }
                    do { try fm.removeItem(at: url) } catch { failed += 1 }
                }
                // Remove folders the cleanup left empty, deepest first.
                for url in emptied.reversed() {
                    if (try? fm.contentsOfDirectory(atPath: url.path))?.isEmpty == true {
                        try? fm.removeItem(at: url)
                    }
                }
            } else {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
                if !isDir.boolValue {
                    do { try forceRemove(p) } catch { failed += 1 }
                    continue
                }
                guard let items = try? fm.contentsOfDirectory(atPath: p) else { continue }
                for item in items {
                    do { try forceRemove(p + "/" + item) } catch { failed += 1 }
                }
            }
        }
        return failed
    }

    /// Removes a file or folder. Read-only trees (Bazel, Go) are made writable first.
    /// Instant for the caller: big trees are moved aside and deleted in the background.
    static func forceRemove(_ path: String) throws {
        try Deleter.shared.remove(path)
    }
}

// MARK: - Command-line tools

enum Tools {
    /// GUI apps get a minimal PATH, so look where package managers and Docker put things.
    static let searchPath: [String] = {
        let h = NSHomeDirectory()
        return ["/opt/homebrew/bin", "/usr/local/bin", h + "/.docker/bin", h + "/.orbstack/bin",
                "/Applications/Docker.app/Contents/Resources/bin", "/Applications/OrbStack.app/Contents/MacOS/xbin",
                h + "/.local/bin", "/usr/bin", "/bin"]
    }()

    static func find(_ name: String) -> String? {
        searchPath.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    struct Output {
        let status: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
    }

    static func run(_ exe: String, _ args: [String], timeout: TimeInterval) -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath.joined(separator: ":")
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            return Output(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let timedOut = group.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            p.terminate()
            _ = group.wait(timeout: .now() + 2)
        }
        p.waitUntilExit()
        return Output(status: p.terminationStatus,
                      stdout: String(decoding: outData, as: UTF8.self),
                      stderr: String(decoding: errData, as: UTF8.self),
                      timedOut: timedOut)
    }
}

struct ToolError: Error {
    let message: String
}

enum Docker {
    /// Bytes `prune` would free, from `docker system df`.
    static func reclaimable(_ scope: DockerScope) -> Result<Int64, ToolError> {
        guard let docker = Tools.find("docker") else { return .failure(ToolError(message: "Docker CLI not found")) }
        let r = Tools.run(docker, ["system", "df", "--format", "{{json .}}"], timeout: 10)
        guard r.status == 0, !r.timedOut else {
            return .failure(ToolError(message: "Docker isn't running"))
        }
        var total: Int64 = 0
        for line in r.stdout.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["Type"] as? String,
                  let rec = obj["Reclaimable"] as? String else { continue }
            let wanted: Bool
            switch scope {
            case .images: wanted = type == "Images" || type == "Containers" || type == "Build Cache"
            case .volumes: wanted = type == "Local Volumes"
            }
            if wanted { total += parseSize(rec) }
        }
        return .success(total)
    }

    static func prune(_ scope: DockerScope) -> Bool {
        guard let docker = Tools.find("docker") else { return false }
        let args: [String]
        switch scope {
        case .images: args = ["system", "prune", "--all", "--force"]
        case .volumes: args = ["volume", "prune", "--all", "--force"]
        }
        return Tools.run(docker, args, timeout: 1800).status == 0
    }

    /// Parses Docker's human sizes ("1.234GB", "512.3MB (40%)", "0B"); Docker uses powers of 1000.
    static func parseSize(_ s: String) -> Int64 {
        let token = s.split(separator: " ").first.map(String.init) ?? ""
        let digits = token.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(digits) else { return 0 }
        let unit = token.dropFirst(digits.count).uppercased()
        let mult: Double
        switch unit {
        case "KB": mult = 1e3
        case "MB": mult = 1e6
        case "GB": mult = 1e9
        case "TB": mult = 1e12
        default: mult = 1
        }
        return Int64((value * mult).rounded())
    }
}
