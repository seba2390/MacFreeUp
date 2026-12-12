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
        case .overview: "gauge.with.dots.needle.67percent"
        case .explorer: "folder"
        case .artifacts: "hammer"
        case .largeFiles: "doc.on.doc"
        }
    }
}

struct VolumeInfo {
    let name: String
    let total: Int64
    let available: Int64
    var used: Int64 { total - available }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    static func read() -> VolumeInfo? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeLocalizedNameKey,
                                                        .volumeAvailableCapacityForImportantUsageKey]),
              let total = v.volumeTotalCapacity,
              let avail = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return VolumeInfo(name: v.volumeLocalizedName ?? "Macintosh HD", total: Int64(total), available: avail)
    }
}

struct ToastMessage: Equatable {
    let id = UUID()
    let text: String
    var canUndo = false
}

/// All app state. Mutated on the main thread only; scan workers hand results over through `Scanner.drain()`.
@Observable
final class AppModel {
    let settings = AppSettings()
    var section: SidebarSection? = .overview
    var scanRoot: String = NSHomeDirectory()
    var root: DirNode?
    var current: DirNode?
    var isScanning = false
    var progressFiles = 0
    var progressBytes: Int64 = 0
    var scanElapsed: Double = 0
    var lastScanSeconds: Double?
    /// Bumped whenever the tree changes; views read it so they redraw.
    var revision = 0
    var unreadableCount = 0
    var protectedCount = 0
    var artifacts: [DirNode] = []
    var bigFiles: [FileItem] = []
    var targets: [CleanTarget] = []
    var busyTargets: Set<String> = []
    var measuringTargets: Set<String> = []
    var isDeleting = false
    var volume = VolumeInfo.read()
    var hasFullDiskAccess = Privacy.hasFullDiskAccess()
    /// Bundle IDs of running apps, kept current by launch and quit notifications, so rows can
    /// tell "quit X first" without asking the system while they draw.
    var runningBundleIDs: Set<String> = AppModel.currentRunningIDs()
    var searchText = ""
    var searchHits: [SearchHit] = []
    var toast: ToastMessage?
    /// Folders being rescanned on their own (after a clean, or on request).
    var refreshingPaths: Set<String> = []
    /// Deleted folders are still being removed from disk in the background.
    var freeingSpace = false

    @ObservationIgnored private var assembler = TreeAssembler()
    @ObservationIgnored private var scanner: Scanner?
    @ObservationIgnored private var refreshers: [(scanner: Scanner, node: DirNode)] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var scanStart = Date()
    @ObservationIgnored private var searchGeneration = 0
    @ObservationIgnored private var lastTrash: [(original: String, trashed: URL)] = []
    @ObservationIgnored private var observedSessionAge: Int
    @ObservationIgnored private var observedSkipProtected: Bool
    @ObservationIgnored private let measureQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 6
        q.qualityOfService = .utility
        return q
    }()

    init() {
        observedSessionAge = settings.sessionAgeDays
        observedSkipProtected = settings.skipProtected
        Deleter.shared.onChange = { [weak self] busy in
            self?.freeingSpace = busy
            self?.volume = .read()
        }
        Deleter.shared.resumeLeftovers()
        loadTargets()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                let ids = AppModel.currentRunningIDs()
                if self?.runningBundleIDs != ids { self?.runningBundleIDs = ids }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.appBecameActive() }
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--scan"), i + 1 < args.count {
            let path = (args[i + 1] as NSString).expandingTildeInPath
            DispatchQueue.main.async { self.startScan(path: path) }
        }
    }

    private func appBecameActive() {
        let fda = Privacy.hasFullDiskAccess()
        if fda != hasFullDiskAccess {
            hasFullDiskAccess = fda
            loadTargets()   // finds what lives in protected folders, and measures what was blocked
        }
        volume = .read()
    }

    // MARK: Scanning

    func startScan(path: String? = nil) {
        if let path { scanRoot = path }
        scanner?.cancel()
        for r in refreshers { r.scanner.cancel() }
        refreshers = []
        refreshingPaths = []
        hasFullDiskAccess = Privacy.hasFullDiskAccess()

        let rootPath = scanRoot
        let root = DirNode(name: rootPath, parent: nil)
        root.attached = true
        root.pendingJobs = 1
        var st = stat()
        if lstat(rootPath, &st) == 0 { root.mtime = Walker.date(st.st_mtimespec) }
        self.root = root
        current = root
        assembler = TreeAssembler()
        searchHits = []

        let scanner = Scanner(options: settings.scanOptions(hasFullDiskAccess: hasFullDiskAccess))
        self.scanner = scanner
        isScanning = true
        progressFiles = 0
        progressBytes = 0
        scanElapsed = 0
        lastScanSeconds = nil
        scanStart = Date()
        publish()
        scanner.start(target: root, path: rootPath) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.scanner === scanner else { return }
                self.finishScan()
            }
        }
        startTimer()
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
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        var changed = false
        if let s = scanner {
            let snap = s.progress.snapshot
            progressFiles = snap.files
            progressBytes = snap.bytes
            scanElapsed = Date().timeIntervalSince(scanStart)
            changed = absorb(s) || changed
        }
        for r in refreshers { changed = absorb(r.scanner) || changed }
        if changed { publish() }
        if scanner == nil && refreshers.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    private func absorb(_ s: Scanner) -> Bool {
        let results = s.drain()
        for r in results { assembler.apply(r) }
        return !results.isEmpty
    }

    private func publish() {
        artifacts = assembler.artifacts
        bigFiles = assembler.bigFiles
        unreadableCount = assembler.unreadable
        protectedCount = assembler.protectedCount
        revision &+= 1
    }

    private func finishScan() {
        if let s = scanner { _ = absorb(s) }
        scanner = nil
        isScanning = false
        lastScanSeconds = Date().timeIntervalSince(scanStart)
        publish()
        tick()
        volume = .read()
        if !searchText.isEmpty { runSearch() }
    }

    /// Rescans one folder of the tree, e.g. after something inside it was cleaned. Folders at the
    /// depth limit get listed, `settings.depthLimit` levels deep from there.
    func refresh(_ node: DirNode) {
        guard !isScanning, !node.isGone, node.fixedPath == nil, !node.skipped else { return }
        let path = node.path
        // Overlapping refreshes would count the same files twice.
        if refreshingPaths.contains(where: { $0 == path || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }) { return }

        var n: DirNode? = node.parent
        while let x = n {
            x.size -= node.size
            x.fileCount -= node.fileCount
            n = x.parent
        }
        for c in node.children { c.removed = true }
        for f in node.files { f.removed = true }
        for a in assembler.artifacts where a.owner === node { a.removed = true }
        node.children = []
        node.files = []
        node.size = 0
        node.fileCount = 0
        node.unreadable = false
        node.truncated = false
        node.unmeasured = false
        node.isProtected = false
        node.pendingJobs = 1
        pruneRemoved()

        var options = settings.scanOptions(hasFullDiskAccess: hasFullDiskAccess)
        if Privacy.isPromptPath(path) { options.protectedPaths = []; options.protectedParents = [] }
        let scanner = Scanner(options: options)
        refreshers.append((scanner, node))
        refreshingPaths.insert(path)
        scanner.start(target: node, path: path) { [weak self] in
            DispatchQueue.main.async {
                guard let self, let i = self.refreshers.firstIndex(where: { $0.scanner === scanner }) else { return }
                _ = self.absorb(scanner)
                self.refreshers.remove(at: i)
                self.refreshingPaths.remove(path)
                self.publish()
                self.volume = .read()
                if !self.searchText.isEmpty { self.runSearch() }
            }
        }
        startTimer()
        publish()
    }

    /// Lists a folder that sits at the depth limit, then opens it.
    func index(_ node: DirNode) {
        refresh(node)
        current = node
        section = .explorer
    }

    /// The tree folder at `path`, or the deepest folder above it that is in the tree.
    func node(at path: String) -> (node: DirNode, exact: Bool)? {
        guard let root else { return nil }
        let base = root.path
        if path == base { return (root, true) }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard path.hasPrefix(prefix) else { return nil }
        var n = root
        for comp in path.dropFirst(prefix.count).split(separator: "/") {
            guard let c = n.children.first(where: { $0.name == comp }) else { return (n, false) }
            n = c
        }
        return (n, true)
    }

    /// Brings the tree up to date for folders whose contents changed outside a scan.
    func refreshTree(paths: [String]) {
        guard root != nil, !isScanning else { return }
        var nodes: [DirNode] = []
        for p in paths {
            guard let hit = node(at: p) else { continue }
            if hit.exact || hit.node.truncated, hit.node !== root { nodes.append(hit.node) }
        }
        // Parents first; drop folders inside another one being refreshed.
        nodes.sort { $0.path.count < $1.path.count }
        var chosen: [DirNode] = []
        for n in nodes where !chosen.contains(where: { $0 === n || n.path.hasPrefix($0.path + "/") }) {
            chosen.append(n)
        }
        chosen.forEach(refresh)
    }

    // MARK: Search

    func runSearch() {
        searchGeneration += 1
        let gen = searchGeneration
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { searchHits = []; return }
        let needle = Array(q.lowercased().utf8)
        let dirs = assembler.dirs
        let files = assembler.bigFiles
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
        if node.fixedPath != nil {
            reveal(node.path)
            return
        }
        if node.truncated && !node.unmeasured && !node.pending {
            index(node)
        } else {
            current = node
            section = .explorer
        }
        searchText = ""
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func copyPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    func openFullDiskAccess() { Privacy.openFullDiskAccessSettings() }

    /// Scans again with the folders macOS asks about included.
    func includeProtectedAndRescan() {
        settings.skipProtected = false
        settingsChanged()
        startScan()
    }

    /// From the Overview's privacy card: read Downloads and the Desktop, letting macOS ask.
    func askForProtectedFolders() {
        settings.skipProtected = false
        settingsChanged()
    }

    // MARK: Removing things

    /// Moves to the Trash (undoable from Finder, or with Undo in the toast).
    func trash(dirs: [DirNode], files: [FileItem]) {
        var moved: Int64 = 0
        var failed: [String] = []
        var records: [(String, URL)] = []
        for d in dirs where !d.isGone {
            let p = d.path
            do {
                var out: NSURL?
                try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &out)
                if let out { records.append((p, out as URL)) }
                moved += d.size
                detach(d)
            } catch { failed.append(d.name) }
        }
        for f in files where !f.isGone {
            let p = f.path
            do {
                var out: NSURL?
                try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &out)
                if let out { records.append((p, out as URL)) }
                moved += f.size
                detach(f)
            } catch { failed.append(f.name) }
        }
        withExtendedLifetime((dirs, files)) { pruneRemoved() }
        lastTrash = records
        var text = "Moved \(Fmt.size(moved)) to the Trash."
        if !failed.isEmpty { text += " Couldn't move: \(failed.prefix(3).joined(separator: ", "))." }
        toast = ToastMessage(text: text, canUndo: !records.isEmpty)
        measureTargets(ids: ["trash"])
    }

    func undoTrash() {
        let records = lastTrash
        lastTrash = []
        var restored = 0
        for r in records {
            do {
                try FileManager.default.moveItem(at: r.trashed, to: URL(fileURLWithPath: r.original))
                restored += 1
            } catch {}
        }
        refreshTree(paths: Array(Set(records.map { ($0.original as NSString).deletingLastPathComponent })))
        toast = ToastMessage(text: restored == records.count
                             ? "Put back \(restored) item\(restored == 1 ? "" : "s")."
                             : "Put back \(restored) of \(records.count) items; the rest are no longer in the Trash.")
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
                withExtendedLifetime(done) { self.pruneRemoved() }
                self.isDeleting = false
                var text = "Freed \(Fmt.size(freed)) by deleting \(done.count) folder\(done.count == 1 ? "" : "s")."
                if !failed.isEmpty { text += " \(failed.count) couldn't be fully removed." }
                self.toast = ToastMessage(text: text)
            }
        }
    }

    private func detach(_ d: DirNode) {
        guard !d.removed else { return }
        d.removed = true
        var a = d.container
        while let n = a {
            n.size -= d.size
            n.fileCount -= d.fileCount
            a = n.container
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
            a = n.container
        }
        f.parent?.files.removeAll { $0 === f }
    }

    private func pruneRemoved() {
        assembler.dirs.removeAll { $0.isGone }
        assembler.artifacts.removeAll { $0.isGone }
        assembler.bigFiles.removeAll { $0.isGone }
        searchHits.removeAll { $0.isGone }
        if let c = current, c.isGone {
            current = c.ancestors.last { !$0.isGone } ?? root
        }
        publish()
        volume = .read()
    }

    // MARK: Clean targets

    private static let sizeCacheKey = "targetSizes"

    static func currentRunningIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    @ObservationIgnored private var catalogGeneration = 0

    /// Builds the catalog in the background (it lists Downloads and compares duplicate files),
    /// then measures every target found on this Mac.
    private func loadTargets() {
        catalogGeneration += 1
        let generation = catalogGeneration
        let age = settings.sessionAgeDays
        DispatchQueue.global(qos: .userInitiated).async {
            let found = CleanTarget.catalog(sessionAgeDays: age).filter(\.isInstalled).map { t in
                var t = t
                t.presentPaths = t.existingPaths
                return t
            }
            DispatchQueue.main.async {
                guard generation == self.catalogGeneration else { return }
                let cache = UserDefaults.standard.dictionary(forKey: Self.sizeCacheKey) as? [String: NSNumber] ?? [:]
                self.targets = found.map { t in
                    var t = t
                    if let s = cache[t.id] { t.size = s.int64Value; t.stale = true }
                    return t
                }
                self.measureTargets()
            }
        }
    }

    /// Call when settings that change the catalog were edited.
    func settingsChanged() {
        if settings.sessionAgeDays != observedSessionAge || settings.skipProtected != observedSkipProtected {
            observedSessionAge = settings.sessionAgeDays
            observedSkipProtected = settings.skipProtected
            loadTargets()
        }
    }

    func rediscoverTargets() {
        loadTargets()
    }

    func measureTargets(ids: Set<String>? = nil) {
        let snapshot = targets.filter { ids == nil || ids!.contains($0.id) }
        // Measured in parallel so one huge cache (Bazel sandboxes) doesn't hold up the rest.
        for t in snapshot {
            guard !measuringTargets.contains(t.id) else { continue }
            if t.liveMeasure {
                startLiveMeasure(t)
                continue
            }
            measuringTargets.insert(t.id)
            measureQueue.addOperation {
                let r = CleanTarget.measure(t)
                DispatchQueue.main.async { self.store(t.id, r) }
            }
        }
    }

    // MARK: Live measuring

    /// Running totals for targets measured live (Bazel output bases with millions of files).
    private final class LiveMeasure {
        var scanners: [Scanner] = []
        /// Bytes of plain files among the paths, counted up front.
        var fixedBytes: Int64 = 0
        var remaining = 0
        var blocked = false
        var incomplete = false
        var timer: Timer?

        var bytes: Int64 { scanners.reduce(fixedBytes) { $0 + $1.progress.snapshot.bytes } }
        var files: Int { scanners.reduce(0) { $0 + $1.progress.snapshot.files } }
    }

    @ObservationIgnored private var liveMeasures: [String: LiveMeasure] = [:]
    /// Files counted so far, per live-measured target.
    var liveFileCounts: [String: Int] = [:]

    func isLiveMeasuring(_ id: String) -> Bool { liveFileCounts[id] != nil }

    static let liveUpdateInterval: TimeInterval = 5

    private func startLiveMeasure(_ t: CleanTarget) {
        guard liveMeasures[t.id] == nil else { return }
        let live = LiveMeasure()
        liveMeasures[t.id] = live
        measuringTargets.insert(t.id)
        liveFileCounts[t.id] = 0
        for p in t.paths {
            var st = stat()
            guard lstat(p, &st) == 0 else { continue }
            guard (st.st_mode & S_IFMT) == S_IFDIR else {
                live.fixedBytes += Int64(st.st_blocks) * 512
                continue
            }
            live.remaining += 1
            let s = Scanner.startMeasuring(p, threads: 4, budget: nil) { _, readable, complete in
                DispatchQueue.main.async {
                    if !readable { live.blocked = true }
                    if !complete { live.incomplete = true }
                    live.remaining -= 1
                    if live.remaining == 0 { self.finishLiveMeasure(t.id, live) }
                }
            }
            live.scanners.append(s)
        }
        if live.remaining == 0 {
            finishLiveMeasure(t.id, live)
            return
        }
        live.timer = Timer.scheduledTimer(withTimeInterval: Self.liveUpdateInterval, repeats: true) { [weak self] _ in
            guard let self, let i = self.targets.firstIndex(where: { $0.id == t.id }) else { return }
            self.targets[i].size = live.bytes
            self.targets[i].partial = true
            self.targets[i].stale = false
            self.liveFileCounts[t.id] = live.files
        }
    }

    /// Stops a live measurement; the size so far is kept as a lower bound.
    func stopMeasuring(_ id: String) {
        guard let live = liveMeasures[id] else { return }
        live.incomplete = true
        live.scanners.forEach { $0.cancel() }
    }

    private func finishLiveMeasure(_ id: String, _ live: LiveMeasure) {
        guard liveMeasures[id] === live else { return }
        live.timer?.invalidate()
        liveMeasures[id] = nil
        liveFileCounts[id] = nil
        store(id, CleanTarget.Measurement(bytes: live.bytes, blocked: live.blocked, partial: live.incomplete), now: true)
    }

    @ObservationIgnored private var pendingResults: [String: CleanTarget.Measurement] = [:]
    @ObservationIgnored private var flushScheduled = false

    /// Records a measurement. Results are applied in batches (about ten times a second), so the
    /// many results of a full measurement redraw the overview a few times instead of once each.
    /// `now` applies it at once, for results the user is waiting on (after clearing).
    private func store(_ id: String, _ r: CleanTarget.Measurement, now: Bool = false) {
        pendingResults[id] = r
        if now {
            flushResults()
        } else if !flushScheduled {
            flushScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.flushResults() }
        }
    }

    private func flushResults() {
        flushScheduled = false
        guard !pendingResults.isEmpty else { return }
        let results = pendingResults
        pendingResults = [:]
        // Change the observed collections once each, not once per result.
        var updated = targets
        var measuring = measuringTargets
        var cache = UserDefaults.standard.dictionary(forKey: Self.sizeCacheKey) as? [String: NSNumber] ?? [:]
        let index = Dictionary(updated.indices.map { (updated[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, r) in results {
            measuring.remove(id)
            guard let i = index[id] else { continue }
            updated[i].size = r.unavailable == nil ? r.bytes : nil
            updated[i].blocked = r.blocked
            updated[i].unavailable = r.unavailable
            updated[i].stale = false
            updated[i].partial = r.partial
            if let present = r.present { updated[i].presentPaths = present }
            cache[id] = r.unavailable == nil ? NSNumber(value: r.bytes) : nil
        }
        targets = updated
        measuringTargets = measuring
        UserDefaults.standard.set(cache, forKey: Self.sizeCacheKey)
    }

    var reclaimable: Int64 { targets.reduce(0) { $0 + ($1.size ?? 0) } }

    func clean(_ target: CleanTarget) {
        clean([target])
    }

    /// Cleans one after another, re-measures each, and refreshes those folders in the scanned tree.
    func clean(_ list: [CleanTarget]) {
        let list = list.filter { !busyTargets.contains($0.id) }
        guard !list.isEmpty else { return }
        for t in list {
            busyTargets.insert(t.id)
            stopMeasuring(t.id)
        }
        let paths = list.flatMap(\.existingPaths)
        DispatchQueue.global(qos: .userInitiated).async {
            var freed: Int64 = 0
            var failed = 0
            for t in list {
                let before = t.size ?? 0
                failed += CleanTarget.clean(t)
                let after = CleanTarget.measure(t)
                freed += max(before - after.bytes, 0)
                DispatchQueue.main.async {
                    self.store(t.id, after, now: true)
                    self.busyTargets.remove(t.id)
                }
            }
            DispatchQueue.main.async {
                self.volume = .read()
                let what = list.count == 1 ? list[0].title : "\(list.count) items"
                var text = "Freed \(Fmt.size(freed)) from \(what)."
                if failed > 0 { text += " \(failed) item\(failed == 1 ? " was" : "s were") in use or protected." }
                self.toast = ToastMessage(text: text)
                self.refreshTree(paths: paths)
            }
        }
    }
}
