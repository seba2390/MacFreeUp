import AppKit
import Observation

enum SidebarSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case explorer = "Explorer"
    case artifacts = "Build Artifacts"
    case largeFiles = "Large Files"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: "internaldrive"
        case .explorer: "folder"
        case .artifacts: "hammer"
        case .largeFiles: "doc.on.doc"
        }
    }
}

struct VolumeInfo {
    let total: Int64
    let available: Int64
    var used: Int64 { total - available }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    static func read() -> VolumeInfo? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                        .volumeAvailableCapacityForImportantUsageKey]),
              let total = v.volumeTotalCapacity,
              let avail = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return VolumeInfo(total: Int64(total), available: avail)
    }
}

/// All app state. Mutated on the main thread only; scan workers hand results over via the main queue.
@Observable
final class AppModel {
    var section: SidebarSection? = .overview
    var scanRoot: String = NSHomeDirectory()
    var root: DirNode?
    var current: DirNode?
    var isScanning = false
    var progressFiles = 0
    var progressBytes: Int64 = 0
    var lastScanSeconds: Double?
    /// Bumped whenever the tree changes; views read it so they redraw.
    var revision = 0
    var unreadableCount = 0
    var artifacts: [DirNode] = []
    var bigFiles: [FileItem] = []
    var targets: [CleanTarget] = CleanTarget.defaults()
    var busyTargets: Set<String> = []
    var isDeleting = false
    var volume = VolumeInfo.read()
    /// Bumped when apps launch or quit, so "quit X first" states refresh.
    var runningAppsRevision = 0
    var searchText = ""
    var searchHits: [SearchHit] = []
    var message: String?

    // Buffers filled while scanning and published a few times per second.
    @ObservationIgnored private var allDirs: [DirNode] = []
    @ObservationIgnored private var artifactBuf: [DirNode] = []
    @ObservationIgnored private var fileBuf: [FileItem] = []
    @ObservationIgnored private var unreadableBuf = 0
    @ObservationIgnored private var scanner: Scanner?
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var scanStart = Date()
    @ObservationIgnored private var searchGeneration = 0
    @ObservationIgnored private let measureQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 3
        q.qualityOfService = .utility
        return q
    }()

    init() {
        measureTargets()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.runningAppsRevision &+= 1
            }
        }
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--scan"), i + 1 < args.count {
            let path = (args[i + 1] as NSString).expandingTildeInPath
            DispatchQueue.main.async { self.startScan(path: path) }
        }
    }

    // MARK: Scanning

    func startScan(path: String? = nil) {
        if let path { scanRoot = path }
        scanner?.cancel()
        let scanner = Scanner()
        self.scanner = scanner
        let rootPath = scanRoot
        isScanning = true
        progressFiles = 0
        progressBytes = 0
        lastScanSeconds = nil
        scanStart = Date()
        startTimer()

        DispatchQueue.global(qos: .utility).async {
            let (out, jobs) = scanner.skeleton(rootPath: rootPath)
            DispatchQueue.main.async {
                guard self.scanner === scanner else { return }
                self.root = out.node
                self.current = out.node
                self.allDirs = out.dirs
                self.artifactBuf = out.artifacts
                self.fileBuf = out.files
                self.unreadableBuf = out.unreadable
                self.dirty = true
                self.publish()
                scanner.run(jobs: jobs, onResult: { job, result in
                    DispatchQueue.main.async {
                        guard self.scanner === scanner, !job.placeholder.isGone else { return }
                        Scanner.graft(job.placeholder, result)
                        self.allDirs.append(contentsOf: result.dirs)
                        self.artifactBuf.append(contentsOf: result.artifacts)
                        self.fileBuf.append(contentsOf: result.files)
                        self.unreadableBuf += result.unreadable
                        self.dirty = true
                    }
                }, onFinish: {
                    DispatchQueue.main.async {
                        guard self.scanner === scanner else { return }
                        self.finishScan()
                    }
                })
            }
        }
    }

    func cancelScan() { scanner?.cancel() }

    func chooseAndScan() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: scanRoot)
        panel.prompt = "Scan"
        panel.message = "Choose a folder to scan"
        if panel.runModal() == .OK, let url = panel.url { startScan(path: url.path) }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        if let s = scanner?.progress.snapshot {
            progressFiles = s.files
            progressBytes = s.bytes
        }
        if dirty { publish() }
    }

    private func publish() {
        dirty = false
        artifacts = artifactBuf
        bigFiles = fileBuf
        unreadableCount = unreadableBuf
        revision &+= 1
    }

    private func finishScan() {
        tick()
        publish()
        isScanning = false
        lastScanSeconds = Date().timeIntervalSince(scanStart)
        timer?.invalidate()
        timer = nil
        volume = .read()
        if !searchText.isEmpty { runSearch() }
    }

    // MARK: Search

    func runSearch() {
        searchGeneration += 1
        let gen = searchGeneration
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { searchHits = []; return }
        let needle = Array(q.lowercased().utf8)
        let dirs = allDirs
        let files = fileBuf
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.12) {
            var hits: [SearchHit] = []
            for d in dirs where nameMatches(d.name, needle) { hits.append(.dir(d)) }
            for f in files where nameMatches(f.name, needle) { hits.append(.file(f)) }
            DispatchQueue.main.async {
                guard gen == self.searchGeneration else { return }
                hits.removeAll { $0.isGone }
                hits.sort { $0.size > $1.size }
                self.searchHits = Array(hits.prefix(500))
            }
        }
    }

    // MARK: Navigation & Finder

    func open(_ node: DirNode) {
        current = node
        section = .explorer
        searchText = ""
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func copyPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    func openFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Removing things

    /// Moves to the Trash (undoable from Finder).
    func trash(dirs: [DirNode], files: [FileItem]) {
        var moved: Int64 = 0
        var failed: [String] = []
        for d in dirs where !d.isGone {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: d.path), resultingItemURL: nil)
                moved += d.size
                detach(d)
            } catch { failed.append(d.name) }
        }
        for f in files where !f.isGone {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: f.path), resultingItemURL: nil)
                moved += f.size
                detach(f)
            } catch { failed.append(f.name) }
        }
        pruneRemoved(keeping: dirs as [AnyObject] + files as [AnyObject])
        var text = "Moved \(Fmt.size(moved)) to the Trash. Empty the Trash to free the space."
        if !failed.isEmpty { text += " Couldn't move: \(failed.prefix(3).joined(separator: ", "))." }
        message = text
        measureTargets(ids: ["trash"])
    }

    /// Permanent delete, for folders that tools rebuild (build artifacts).
    func deletePermanently(_ dirs: [DirNode]) {
        let items = dirs.filter { !$0.isGone }.map { ($0, $0.path) }
        guard !items.isEmpty else { return }
        isDeleting = true
        DispatchQueue.global(qos: .userInitiated).async {
            var done: [DirNode] = []
            var failed: [String] = []
            for (d, p) in items {
                do {
                    try CleanTarget.forceRemove(p)
                    done.append(d)
                } catch {
                    failed.append((p as NSString).lastPathComponent)
                }
            }
            DispatchQueue.main.async {
                let freed = done.reduce(Int64(0)) { $0 + $1.size }
                for d in done { self.detach(d) }
                self.pruneRemoved(keeping: done)
                self.isDeleting = false
                var text = "Freed \(Fmt.size(freed)) by deleting \(done.count) folder\(done.count == 1 ? "" : "s")."
                if !failed.isEmpty { text += " \(failed.count) couldn't be fully removed." }
                self.message = text
            }
        }
    }

    private func detach(_ d: DirNode) {
        guard !d.removed else { return }
        d.removed = true
        var a = d.parent
        while let n = a {
            n.size -= d.size
            n.fileCount -= d.fileCount
            a = n.parent
        }
        d.parent?.children.removeAll { $0 === d }
    }

    private func detach(_ f: FileItem) {
        guard !f.removed else { return }
        f.removed = true
        var a = f.parent
        while let n = a {
            n.size -= f.size
            n.fileCount -= 1
            a = n.parent
        }
        f.parent?.files.removeAll { $0 === f }
    }

    private func pruneRemoved(keeping: [AnyObject]) {
        withExtendedLifetime(keeping) {
            allDirs.removeAll { $0.isGone }
            artifactBuf.removeAll { $0.isGone }
            fileBuf.removeAll { $0.isGone }
            searchHits.removeAll { $0.isGone }
            if let c = current, c.isGone {
                current = c.ancestors.last { !$0.isGone } ?? root
            }
        }
        publish()
        volume = .read()
    }

    // MARK: Quick clean targets

    func measureTargets(ids: Set<String>? = nil) {
        let snapshot = targets.filter { ids == nil || ids!.contains($0.id) }
        // Measured in parallel so one huge cache (Bazel sandboxes) doesn't hold up the rest.
        for t in snapshot {
            measureQueue.addOperation {
                let r = CleanTarget.measure(t)
                DispatchQueue.main.async {
                    guard let i = self.targets.firstIndex(where: { $0.id == t.id }) else { return }
                    self.targets[i].size = r.bytes
                    self.targets[i].blocked = r.blocked
                }
            }
        }
    }

    func clean(_ target: CleanTarget) {
        busyTargets.insert(target.id)
        let before = target.size ?? 0
        DispatchQueue.global(qos: .userInitiated).async {
            let failed = CleanTarget.clean(target)
            let after = CleanTarget.measure(target)
            DispatchQueue.main.async {
                if let i = self.targets.firstIndex(where: { $0.id == target.id }) {
                    self.targets[i].size = after.bytes
                    self.targets[i].blocked = after.blocked
                }
                self.busyTargets.remove(target.id)
                self.volume = .read()
                var text = "Freed \(Fmt.size(before - after.bytes)) from \(target.title)."
                if failed > 0 { text += " \(failed) item\(failed == 1 ? "" : "s") were in use or protected." }
                if self.root != nil { text += " Rescan to refresh folder sizes." }
                self.message = text
            }
        }
    }
}
