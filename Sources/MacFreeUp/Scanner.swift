import Foundation
import Darwin

// MARK: - Bulk directory reading

/// Reads directory entries with `getattrlistbulk`: one system call returns the name, type, size
/// and dates of many entries at once, which is several times faster than `readdir` + `lstat`
/// (what `fts` and `du` do) on folders full of small files.
enum BulkDir {
    struct Entry {
        /// Valid only inside the callback.
        let name: UnsafePointer<UInt8>
        let nameLength: Int
        let isDir: Bool
        let allocated: Int64
        let mtime: timespec
        let dev: Int32
        let fileID: UInt64
        let linkCount: UInt32

        var string: String {
            String(decoding: UnsafeBufferPointer(start: name, count: nameLength), as: UTF8.self)
        }
    }

    static let bufferSize = 128 * 1024

    // attr.h bit values, spelled out because some don't import into Swift as UInt32.
    private static let cmnName: UInt32 = 0x0000_0001
    private static let cmnDevID: UInt32 = 0x0000_0002
    private static let cmnObjType: UInt32 = 0x0000_0008
    private static let cmnModTime: UInt32 = 0x0000_0400
    private static let cmnFileID: UInt32 = 0x0200_0000
    private static let cmnError: UInt32 = 0x2000_0000
    private static let cmnReturnedAttrs: UInt32 = 0x8000_0000
    private static let fileLinkCount: UInt32 = 0x0000_0001
    private static let fileAllocSize: UInt32 = 0x0000_0004
    private static let typeDir: UInt32 = 2 // VDIR

    private static let template: attrlist = {
        var a = attrlist()
        a.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        a.commonattr = cmnReturnedAttrs | cmnName | cmnError | cmnDevID | cmnObjType | cmnModTime | cmnFileID
        a.fileattr = fileLinkCount | fileAllocSize
        return a
    }()

    /// Calls `body` for every entry of the open directory `fd`. Returns false if it couldn't be read.
    @discardableResult
    static func forEach(fd: Int32, buffer: UnsafeMutableRawPointer, _ body: (Entry) -> Void) -> Bool {
        var al = template
        while true {
            let n = getattrlistbulk(fd, &al, buffer, bufferSize, 0)
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            if n == 0 { return true }
            var entry = UnsafeRawPointer(buffer)
            for _ in 0..<n {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                // Layout: length, attribute_set_t of returned attributes, then each returned
                // attribute in bit order, except ATTR_CMN_ERROR, which comes first.
                let common = entry.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                let fileAttrs = entry.loadUnaligned(fromByteOffset: 4 + 12, as: UInt32.self)
                var f = entry + 4 + 20
                var error: UInt32 = 0
                if common & cmnError != 0 { error = f.loadUnaligned(as: UInt32.self); f += 4 }
                var name: UnsafePointer<UInt8>?
                var nameLength = 0
                if common & cmnName != 0 {
                    let offset = Int(f.loadUnaligned(as: Int32.self))
                    let len = Int(f.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
                    name = (f + offset).assumingMemoryBound(to: UInt8.self)
                    nameLength = max(len - 1, 0)
                    f += 8
                }
                var dev: Int32 = 0
                if common & cmnDevID != 0 { dev = f.loadUnaligned(as: Int32.self); f += 4 }
                var type: UInt32 = 0
                if common & cmnObjType != 0 { type = f.loadUnaligned(as: UInt32.self); f += 4 }
                var mtime = timespec()
                if common & cmnModTime != 0 {
                    mtime.tv_sec = f.loadUnaligned(as: Int.self)
                    mtime.tv_nsec = f.loadUnaligned(fromByteOffset: 8, as: Int.self)
                    f += 16
                }
                var fileID: UInt64 = 0
                if common & cmnFileID != 0 { fileID = f.loadUnaligned(as: UInt64.self); f += 8 }
                var links: UInt32 = 1
                if fileAttrs & fileLinkCount != 0 { links = f.loadUnaligned(as: UInt32.self); f += 4 }
                var allocated: Int64 = 0
                if fileAttrs & fileAllocSize != 0 { allocated = f.loadUnaligned(as: Int64.self); f += 8 }

                if error == 0, let name, nameLength > 0 {
                    body(Entry(name: name, nameLength: nameLength, isDir: type == typeDir,
                               allocated: allocated, mtime: mtime, dev: dev, fileID: fileID, linkCount: links))
                }
                entry += length
            }
        }
    }

    static let openFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    /// Total size of a folder without building a tree, for the clean targets. `readable` is false
    /// when macOS privacy protection blocks the folder itself. With `olderThan`, only files last
    /// modified before that date are counted.
    static func size(_ path: String, olderThan: Date? = nil) -> (bytes: Int64, readable: Bool) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return (0, true) }
        if (st.st_mode & S_IFMT) != S_IFDIR {
            if let olderThan, Walker.date(st.st_mtimespec) >= olderThan { return (0, true) }
            return (Int64(st.st_blocks) * 512, true)
        }
        let fd = open(path, openFlags)
        guard fd >= 0 else { return (0, false) }
        defer { close(fd) }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }
        let cutoff = olderThan.map { Int($0.timeIntervalSince1970) }
        var seen = Set<UInt64>()

        func walk(_ fd: Int32) -> (Int64, Bool) {
            var total: Int64 = 0
            var subdirs: [String] = []
            let ok = BulkDir.forEach(fd: fd, buffer: buffer) { e in
                if e.isDir { subdirs.append(e.string); return }
                if let cutoff, e.mtime.tv_sec >= cutoff { return }
                if e.linkCount > 1, !seen.insert(e.fileID).inserted { return }
                total += e.allocated
            }
            for name in subdirs {
                let c = openat(fd, name, openFlags)
                guard c >= 0 else { continue }
                total += walk(c).0
                close(c)
            }
            return (total, ok)
        }
        let (total, ok) = walk(fd)
        return (total, ok)
    }
}

enum Walker {
    @inline(__always) static func date(_ ts: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(ts.tv_sec) + TimeInterval(ts.tv_nsec) / 1e9)
    }
}

// MARK: - Scan state shared between threads

final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var files = 0
    private var bytes: Int64 = 0

    func add(files f: Int, bytes b: Int64) {
        lock.lock(); files += f; bytes += b; lock.unlock()
    }
    var snapshot: (files: Int, bytes: Int64) {
        lock.lock(); defer { lock.unlock() }
        return (files, bytes)
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func cancel() { lock.lock(); flag = true; lock.unlock() }
}

/// Files with several hard links are counted once per scan (pnpm and uv hard-link a lot).
private final class HardLinkSet: @unchecked Sendable {
    private let lock = NSLock()
    private var seen = Set<UInt64>()
    func insert(_ id: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return seen.insert(id).inserted
    }
}

struct ScanOptions {
    /// Folder levels below the scan folder that get their own entries; nil = no limit.
    /// Folders at the limit are measured (or not, see `measureBeyondLimit`) but not listed.
    var depthLimit: Int?
    var measureBeyondLimit = true
    var bigFileThreshold: Int64 = 50 * 1024 * 1024
    var threads = 4
    var qos: QualityOfService = .utility
    /// Stop when this passes; `Scanner.timedOut` then says the totals are incomplete.
    var deadline: Date?
    /// Never opened: cloud mounts and system mount points.
    var skipPaths: Set<String> = []
    /// Never opened, and reported: folders macOS would ask permission for.
    var protectedPaths: Set<String> = []
    /// Every subfolder of these is protected (other apps' data containers).
    var protectedParents: Set<String> = []
}

/// What one scan job found. Applied to the visible tree on the main thread.
final class ScanResult: @unchecked Sendable {
    let target: DirNode
    /// Index jobs: a private folder whose children and files move into `target`.
    var graft: DirNode?
    /// Added to `target` and every folder above it.
    var bytes: Int64 = 0
    var files = 0
    var targetUnreadable = false
    /// Folders new jobs were started for, one entry per job.
    var opens: [DirNode] = []
    var dirs: [DirNode] = []
    var artifacts: [DirNode] = []
    var bigFiles: [FileItem] = []
    /// Big files found beyond the depth limit; added to their parent's `files` on the main thread.
    var looseFiles: [FileItem] = []
    var unreadable = 0
    var protectedCount = 0

    init(target: DirNode) { self.target = target }
}

/// Scans a folder tree on a thread pool. Work is split dynamically: whenever a thread is idle,
/// the busy ones hand it a subfolder, so one huge folder doesn't end up on a single thread.
final class Scanner: @unchecked Sendable {
    enum Mode { case index, size }

    struct Job {
        let target: DirNode
        let path: String
        let depth: Int
        let mode: Mode
        let inArtifact: Bool
        /// Size jobs: path of the folder below `target`.
        let sub: String?
    }

    let options: ScanOptions
    let progress = ScanProgress()
    let cancelFlag = CancelFlag()
    /// Stopped because `options.deadline` passed.
    let timedOut = CancelFlag()
    private let queue = OperationQueue()
    private let lock = NSLock()
    private var queued = 0
    private var outstanding = 0
    private var results: [ScanResult] = []
    private var onFinish: (() -> Void)?
    private let links = HardLinkSet()
    private var rootDev: Int32 = 0

    init(options: ScanOptions) {
        self.options = options
        queue.name = "MacFreeUp.scan"
        queue.maxConcurrentOperationCount = options.threads
        queue.qualityOfService = options.qos
        Scanner.raiseFileLimit()
    }

    /// Starts scanning `path` into `target`, which must be in the visible tree (or be the new root).
    /// `onFinish` runs on a pool thread once every job is done.
    func start(target: DirNode, path: String, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        var st = stat()
        if lstat(path, &st) == 0 { rootDev = st.st_dev }
        spawn(Job(target: target, path: path, depth: 0, mode: .index, inArtifact: target.artifact != nil, sub: nil))
    }

    /// Results finished since the last call, in the order they were produced.
    func drain() -> [ScanResult] {
        lock.lock(); defer { lock.unlock() }
        let r = results
        results.removeAll(keepingCapacity: true)
        return r
    }

    func cancel() { cancelFlag.cancel() }

    fileprivate var wantsWork: Bool {
        lock.lock(); defer { lock.unlock() }
        return queued < options.threads
    }

    fileprivate func spawn(_ job: Job) {
        lock.lock(); queued += 1; outstanding += 1; lock.unlock()
        queue.addOperation { [self] in run(job) }
    }

    private func run(_ job: Job) {
        lock.lock(); queued -= 1; lock.unlock()
        let r = ScanResult(target: job.target)
        if !cancelFlag.isCancelled {
            let fd = open(job.path, BulkDir.openFlags)
            if fd < 0 {
                r.targetUnreadable = true
                r.unreadable += 1
            } else {
                let w = Walk(scanner: self, result: r, rootDev: rootDev)
                switch job.mode {
                case .index:
                    let g = DirNode(name: "", parent: nil)
                    if !w.index(fd: fd, path: job.path, node: g, depth: job.depth, inArtifact: job.inArtifact) {
                        r.targetUnreadable = true
                    }
                    r.graft = g
                    r.bytes = g.size
                    r.files = g.fileCount
                case .size:
                    let t = w.size(fd: fd, path: job.path, owner: job.target, sub: job.sub, inArtifact: job.inArtifact)
                    r.bytes = t.bytes
                    r.files = t.files
                }
                close(fd)
                w.finish()
            }
        }
        lock.lock()
        results.append(r)
        outstanding -= 1
        let done = outstanding == 0
        lock.unlock()
        if done { onFinish?() }
    }

    /// Total size of a folder, measured on several threads (used for the clean targets, some of
    /// which, like Bazel's output base, hold millions of files). `readable` is false when macOS
    /// privacy protection blocks the folder itself.
    /// Gives up after `budget` seconds; `complete` is then false and `bytes` a lower bound.
    static func measure(_ path: String, threads: Int = 6, budget: TimeInterval? = nil) -> (bytes: Int64, readable: Bool, complete: Bool) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return (0, true, true) }
        if (st.st_mode & S_IFMT) != S_IFDIR { return (Int64(st.st_blocks) * 512, true, true) }
        var result: (Int64, Bool, Bool) = (0, true, true)
        let done = DispatchSemaphore(value: 0)
        _ = startMeasuring(path, threads: threads, budget: budget) { b, r, c in
            result = (b, r, c)
            done.signal()
        }
        done.wait()
        return result
    }

    /// Starts measuring the folder at `path` in the background and returns at once. While it
    /// runs, `progress` has the running total; `onFinish` gets the final size on a pool thread
    /// (`complete` is false if it was cancelled or ran out of `budget`).
    static func startMeasuring(_ path: String, threads: Int, budget: TimeInterval?,
                               onFinish: @escaping (_ bytes: Int64, _ readable: Bool, _ complete: Bool) -> Void) -> Scanner {
        var o = ScanOptions()
        o.depthLimit = 1
        o.threads = threads
        o.qos = .utility
        o.bigFileThreshold = .max
        o.skipPaths = Privacy.skipPaths
        o.deadline = budget.map { Date().addingTimeInterval($0) }
        let scanner = Scanner(options: o)
        let root = DirNode(name: path, parent: nil)
        root.attached = true
        root.pendingJobs = 1
        scanner.start(target: root, path: path) { [unowned scanner] in
            let tree = TreeAssembler()
            scanner.drain().forEach(tree.apply)
            onFinish(root.size, !root.unreadable, !scanner.cancelFlag.isCancelled)
        }
        return scanner
    }

    fileprivate func isHardLinkNew(_ id: UInt64) -> Bool { links.insert(id) }

    private static let raiseOnce: Void = {
        var lim = rlimit()
        if getrlimit(RLIMIT_NOFILE, &lim) == 0, lim.rlim_cur < 8192 {
            lim.rlim_cur = min(8192, lim.rlim_max)
            setrlimit(RLIMIT_NOFILE, &lim)
        }
    }()
    private static func raiseFileLimit() { _ = raiseOnce }
}

/// One job's walk. Builds private nodes only; never touches folders in the visible tree.
private final class Walk {
    let scanner: Scanner
    let options: ScanOptions
    let result: ScanResult
    let rootDev: Int32
    let buffer = UnsafeMutableRawPointer.allocate(byteCount: BulkDir.bufferSize, alignment: 16)
    var pendingFiles = 0
    var pendingBytes: Int64 = 0
    var dirsSinceCheck = 0
    var cancelled = false

    init(scanner: Scanner, result: ScanResult, rootDev: Int32) {
        self.scanner = scanner
        self.options = scanner.options
        self.result = result
        self.rootDev = rootDev
    }

    deinit { buffer.deallocate() }

    func finish() {
        scanner.progress.add(files: pendingFiles, bytes: pendingBytes)
        pendingFiles = 0
        pendingBytes = 0
    }

    /// Checks for cancellation and reports progress every few folders.
    private func checkpoint() -> Bool {
        dirsSinceCheck += 1
        if dirsSinceCheck >= 64 || pendingFiles > 4096 {
            dirsSinceCheck = 0
            finish()
            if let d = options.deadline, Date() > d {
                scanner.timedOut.cancel()
                scanner.cancelFlag.cancel()
            }
            cancelled = scanner.cancelFlag.isCancelled
        }
        return !cancelled
    }

    @inline(__always) private func count(_ e: BulkDir.Entry) -> Bool {
        if e.linkCount > 1, !scanner.isHardLinkNew(e.fileID) { return false }
        pendingFiles += 1
        pendingBytes += e.allocated
        return true
    }

    private func isProtected(_ path: String, parent: String) -> Bool {
        options.protectedParents.contains(parent) || options.protectedPaths.contains(path)
    }

    @inline(__always) private func join(_ a: String, _ b: String) -> String {
        a.hasSuffix("/") ? a + b : a + "/" + b
    }

    private struct Sub {
        let name: String
        let mtime: timespec
        let dev: Int32
    }

    /// Lists `fd` into `node`, creating a node per subfolder down to the depth limit.
    func index(fd: Int32, path: String, node: DirNode, depth: Int, inArtifact: Bool) -> Bool {
        guard checkpoint() else { return true }
        var subs: [Sub] = []
        let threshold = options.bigFileThreshold
        let ok = BulkDir.forEach(fd: fd, buffer: buffer) { e in
            if e.isDir { subs.append(Sub(name: e.string, mtime: e.mtime, dev: e.dev)); return }
            guard count(e) else { return }
            node.size += e.allocated
            node.fileCount += 1
            if e.allocated >= threshold {
                let f = FileItem(name: e.string, size: e.allocated, mtime: Walker.date(e.mtime), parent: node)
                node.files.append(f)
                result.bigFiles.append(f)
            }
        }
        if !ok {
            node.unreadable = true
            result.unreadable += 1
        }
        let childDepth = depth + 1
        let truncated = options.depthLimit.map { childDepth >= $0 } ?? false
        for s in subs {
            let childPath = join(path, s.name)
            let child = DirNode(name: s.name, parent: node)
            child.mtime = Walker.date(s.mtime)
            node.children.append(child)
            result.dirs.append(child)
            if s.dev != rootDev || options.skipPaths.contains(childPath) {
                child.skipped = true
                continue
            }
            if isProtected(childPath, parent: path) {
                child.isProtected = true
                result.protectedCount += 1
                continue
            }
            var art = inArtifact
            if !art, let kind = ArtifactKind.detect(name: s.name, exists: { faccessat(fd, $0, F_OK, AT_SYMLINK_NOFOLLOW) == 0 }) {
                child.artifact = kind
                result.artifacts.append(child)
                art = true
            }
            if truncated {
                child.truncated = true
                if !options.measureBeyondLimit {
                    child.unmeasured = true
                    continue
                }
            }
            if !cancelled, scanner.wantsWork {
                scanner.spawn(.init(target: child, path: childPath, depth: childDepth,
                                    mode: truncated ? .size : .index, inArtifact: art, sub: nil))
                result.opens.append(child)
                continue
            }
            let cfd = openat(fd, s.name, BulkDir.openFlags)
            guard cfd >= 0 else {
                child.unreadable = true
                result.unreadable += 1
                continue
            }
            if truncated {
                let t = size(fd: cfd, path: childPath, owner: child, sub: nil, inArtifact: art)
                child.size += t.bytes
                child.fileCount += t.files
            } else {
                _ = index(fd: cfd, path: childPath, node: child, depth: childDepth, inArtifact: art)
            }
            close(cfd)
            node.size += child.size
            node.fileCount += child.fileCount
        }
        return ok
    }

    /// Adds up `fd` without creating nodes. Big files and build folders found on the way are
    /// still reported, attached to `owner`.
    func size(fd: Int32, path: String, owner: DirNode, sub: String?, inArtifact: Bool) -> (bytes: Int64, files: Int) {
        guard checkpoint() else { return (0, 0) }
        var bytes: Int64 = 0
        var files = 0
        var subs: [Sub] = []
        let threshold = options.bigFileThreshold
        let ok = BulkDir.forEach(fd: fd, buffer: buffer) { e in
            if e.isDir { subs.append(Sub(name: e.string, mtime: e.mtime, dev: e.dev)); return }
            guard count(e) else { return }
            bytes += e.allocated
            files += 1
            if e.allocated >= threshold {
                let f = FileItem(name: e.string, size: e.allocated, mtime: Walker.date(e.mtime), parent: owner, subdir: sub)
                result.bigFiles.append(f)
                result.looseFiles.append(f)
            }
        }
        if !ok { result.unreadable += 1 }
        for s in subs {
            let childPath = join(path, s.name)
            if s.dev != rootDev || options.skipPaths.contains(childPath) { continue }
            if isProtected(childPath, parent: path) {
                result.protectedCount += 1
                continue
            }
            let childSub = sub.map { $0 + "/" + s.name } ?? s.name
            if !inArtifact, let kind = ArtifactKind.detect(name: s.name, exists: { faccessat(fd, $0, F_OK, AT_SYMLINK_NOFOLLOW) == 0 }) {
                // Below the depth limit a build folder gets a node of its own outside the tree;
                // jobs started inside it add to it and, through `owner`, to the tree.
                let a = DirNode(name: s.name, parent: nil)
                a.fixedPath = childPath
                a.owner = owner
                a.artifact = kind
                a.mtime = Walker.date(s.mtime)
                result.artifacts.append(a)
                result.dirs.append(a)
                let cfd = openat(fd, s.name, BulkDir.openFlags)
                guard cfd >= 0 else { a.unreadable = true; result.unreadable += 1; continue }
                let t = size(fd: cfd, path: childPath, owner: a, sub: nil, inArtifact: true)
                close(cfd)
                a.size += t.bytes
                a.fileCount += t.files
                bytes += t.bytes
                files += t.files
                continue
            }
            if !cancelled, scanner.wantsWork {
                scanner.spawn(.init(target: owner, path: childPath, depth: 0, mode: .size, inArtifact: inArtifact, sub: childSub))
                result.opens.append(owner)
                continue
            }
            let cfd = openat(fd, s.name, BulkDir.openFlags)
            guard cfd >= 0 else { result.unreadable += 1; continue }
            let t = size(fd: cfd, path: childPath, owner: owner, sub: childSub, inArtifact: inArtifact)
            close(cfd)
            bytes += t.bytes
            files += t.files
        }
        return (bytes, files)
    }
}

// MARK: - Applying results on the main thread

/// Puts scan results into the visible tree. Main thread only.
///
/// A job can finish before the job that created its folder has been applied; such results wait
/// until their folder is attached.
final class TreeAssembler {
    private var waiting: [ObjectIdentifier: [ScanResult]] = [:]
    var dirs: [DirNode] = []
    var artifacts: [DirNode] = []
    var bigFiles: [FileItem] = []
    var unreadable = 0
    var protectedCount = 0

    func apply(_ r: ScanResult) {
        let t = r.target
        guard t.attached else {
            waiting[ObjectIdentifier(t), default: []].append(r)
            return
        }
        if !t.isGone {
            if let g = r.graft {
                for c in g.children { c.parent = t }
                for f in g.files { f.parent = t }
                t.children += g.children
                t.files += g.files
            }
            for f in r.looseFiles { f.parent?.files.append(f) }
            if r.targetUnreadable { t.unreadable = true }
            var n: DirNode? = t
            while let x = n {
                x.size += r.bytes
                x.fileCount += r.files
                n = x.container
            }
            dirs += r.dirs
            artifacts += r.artifacts
            bigFiles += r.bigFiles
            unreadable += r.unreadable
            protectedCount += r.protectedCount
        }
        t.pendingJobs -= 1
        for n in r.opens {
            n.pendingJobs += 1
            n.attached = true
        }
        for n in r.opens {
            if let w = waiting.removeValue(forKey: ObjectIdentifier(n)) { w.forEach(apply) }
        }
    }
}
