import Foundation
import Darwin

struct WalkOutput {
    let node: DirNode
    var dirs: [DirNode] = []
    var artifacts: [DirNode] = []
    var files: [FileItem] = []
    var unreadable = 0
}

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

/// Walks one folder tree with `fts` (the same API `du` uses): one `stat` per entry,
/// never follows symlinks, never crosses onto another volume.
enum Walker {
    static let bigFileThreshold: Int64 = 50 * 1024 * 1024

    /// Never descended into: cloud-provider mounts (listing them can hit the network) and
    /// system mount points.
    static let skippedPaths: Set<String> = [
        NSHomeDirectory() + "/Library/CloudStorage",
        "/Volumes", "/System/Volumes", "/dev", "/private/var/vm",
    ]
    private static let skippedNames: Set<String> = Set(skippedPaths.map { ($0 as NSString).lastPathComponent })

    @inline(__always) static func date(_ ts: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(ts.tv_sec) + TimeInterval(ts.tv_nsec) / 1e9)
    }

    @inline(__always) private static func entryName(_ ent: UnsafeMutablePointer<FTSENT>) -> String {
        let e = ent.pointee
        guard let p = e.fts_path else { return "" }
        let len = Int(e.fts_namelen)
        let start = UnsafeRawPointer(p).advanced(by: Int(e.fts_pathlen) - len)
            .assumingMemoryBound(to: UInt8.self)
        return String(decoding: UnsafeBufferPointer(start: start, count: len), as: UTF8.self)
    }

    static func walk(path: String, inArtifact: Bool, progress: ScanProgress?, cancel: CancelFlag?) -> WalkOutput {
        let root = DirNode(name: (path as NSString).lastPathComponent, parent: nil)
        var out = WalkOutput(node: root)
        guard let cpath = strdup(path) else { return out }
        defer { free(cpath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cpath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
            root.unreadable = true
            out.unreadable = 1
            return out
        }
        defer { fts_close(fts) }

        var stack: [DirNode] = []
        stack.reserveCapacity(64)
        var artifactDepth = inArtifact ? 1 : 0
        var seenHardLinks = Set<UInt64>()
        var pendingFiles = 0
        var pendingBytes: Int64 = 0
        var tick = 0

        while let ent = fts_read(fts) {
            tick &+= 1
            if tick & 2047 == 0 {
                progress?.add(files: pendingFiles, bytes: pendingBytes)
                pendingFiles = 0
                pendingBytes = 0
                if cancel?.isCancelled == true { break }
            }
            let level = Int(ent.pointee.fts_level)
            let info = Int32(ent.pointee.fts_info)

            switch info {
            case FTS_D:
                let node: DirNode
                if level == 0 {
                    node = root
                } else {
                    guard let parent = stack.last else { continue }
                    let name = entryName(ent)
                    node = DirNode(name: name, parent: parent)
                    parent.children.append(node)
                    out.dirs.append(node)
                    if skippedNames.contains(name), skippedPaths.contains(String(cString: ent.pointee.fts_path)) {
                        node.skipped = true
                        fts_set(fts, ent, FTS_SKIP)
                    } else if artifactDepth == 0,
                              let kind = ArtifactKind.detect(name: name, path: { String(cString: ent.pointee.fts_path) }) {
                        node.artifact = kind
                        out.artifacts.append(node)
                    }
                }
                if let st = ent.pointee.fts_statp {
                    node.size += Int64(st.pointee.st_blocks) * 512
                    node.mtime = date(st.pointee.st_mtimespec)
                }
                if level > 0, node.artifact != nil { artifactDepth += 1 }
                stack.append(node)

            case FTS_DP, FTS_DNR, FTS_ERR:
                // Only directories on top of the stack end here; FTS_ERR for a plain file is ignored.
                guard stack.count == level + 1, let node = stack.popLast() else { continue }
                if info != FTS_DP {
                    node.unreadable = true
                    out.unreadable += 1
                }
                if level > 0, node.artifact != nil { artifactDepth -= 1 }
                if let parent = stack.last {
                    parent.size += node.size
                    parent.fileCount += node.fileCount
                }

            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard let parent = stack.last, let st = ent.pointee.fts_statp else { continue }
                if st.pointee.st_nlink > 1, !seenHardLinks.insert(UInt64(st.pointee.st_ino)).inserted { continue }
                let bytes = Int64(st.pointee.st_blocks) * 512
                parent.size += bytes
                parent.fileCount += 1
                pendingFiles += 1
                pendingBytes += bytes
                if bytes >= bigFileThreshold {
                    let f = FileItem(name: entryName(ent), size: bytes, mtime: date(st.pointee.st_mtimespec), parent: parent)
                    parent.files.append(f)
                    out.files.append(f)
                }

            default:
                continue
            }
        }
        progress?.add(files: pendingFiles, bytes: pendingBytes)
        // Stopped early: fold what was counted so totals stay consistent.
        while stack.count > 1 {
            let n = stack.removeLast()
            if let p = stack.last { p.size += n.size; p.fileCount += n.fileCount }
        }
        return out
    }

    /// Total size of a folder without building a tree. `readable` is false when macOS
    /// privacy protection blocks the folder itself. With `olderThan`, only files last
    /// modified before that date are counted.
    static func quickSize(_ path: String, olderThan: Date? = nil) -> (bytes: Int64, readable: Bool) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return (0, true) }
        guard let cpath = strdup(path) else { return (0, true) }
        defer { free(cpath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cpath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else { return (0, false) }
        defer { fts_close(fts) }
        var total: Int64 = 0
        var readable = true
        while let ent = fts_read(fts) {
            switch Int32(ent.pointee.fts_info) {
            case FTS_D, FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard let s = ent.pointee.fts_statp else { continue }
                if let olderThan {
                    guard Int32(ent.pointee.fts_info) == FTS_F,
                          date(s.pointee.st_mtimespec) < olderThan else { continue }
                }
                total += Int64(s.pointee.st_blocks) * 512
            case FTS_DNR:
                if ent.pointee.fts_level == 0 { readable = false }
            default:
                break
            }
        }
        return (total, readable)
    }
}

struct ScanJob {
    let placeholder: DirNode
    let path: String
    let inArtifact: Bool
}

/// Splits a scan into independent subtree jobs and runs them on a small, low-priority pool,
/// so a scan never saturates the machine.
final class Scanner: @unchecked Sendable {
    static let maxThreads = 4

    let progress = ScanProgress()
    let cancelFlag = CancelFlag()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "MacFreeUp.scan"
        q.maxConcurrentOperationCount = Scanner.maxThreads
        q.qualityOfService = .utility
        return q
    }()

    /// Reads the top two levels directly (cheap) and returns one job per folder below that.
    func skeleton(rootPath: String) -> (WalkOutput, [ScanJob]) {
        let root = DirNode(name: rootPath, parent: nil)
        var out = WalkOutput(node: root)
        var jobs: [ScanJob] = []
        var st = stat()
        guard lstat(rootPath, &st) == 0 else {
            root.unreadable = true
            out.unreadable = 1
            return (out, jobs)
        }
        root.size = Int64(st.st_blocks) * 512
        root.mtime = Walker.date(st.st_mtimespec)
        expand(root, path: rootPath, depth: 0, inArtifact: false, dev: st.st_dev, out: &out, jobs: &jobs)
        totalize(root)
        return (out, jobs)
    }

    private func expand(_ node: DirNode, path: String, depth: Int, inArtifact: Bool, dev: dev_t,
                        out: inout WalkOutput, jobs: inout [ScanJob]) {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: path) } catch {
            node.unreadable = true
            out.unreadable += 1
            return
        }
        var files = 0
        var bytes: Int64 = 0
        for name in names {
            let p = path.hasSuffix("/") ? path + name : path + "/" + name
            var st = stat()
            guard lstat(p, &st) == 0 else { continue }
            let blocks = Int64(st.st_blocks) * 512
            if (st.st_mode & S_IFMT) == S_IFDIR {
                let child = DirNode(name: name, parent: node)
                child.size = blocks
                child.mtime = Walker.date(st.st_mtimespec)
                node.children.append(child)
                out.dirs.append(child)
                if st.st_dev != dev || Walker.skippedPaths.contains(p) {
                    child.skipped = true
                    continue
                }
                var art = inArtifact
                if !inArtifact, let kind = ArtifactKind.detect(name: name, path: { p }) {
                    child.artifact = kind
                    out.artifacts.append(child)
                    art = true
                }
                if depth < 1 {
                    expand(child, path: p, depth: depth + 1, inArtifact: art, dev: dev, out: &out, jobs: &jobs)
                } else {
                    child.pending = true
                    jobs.append(ScanJob(placeholder: child, path: p, inArtifact: art))
                }
            } else {
                node.size += blocks
                node.fileCount += 1
                files += 1
                bytes += blocks
                if blocks >= Walker.bigFileThreshold {
                    let f = FileItem(name: name, size: blocks, mtime: Walker.date(st.st_mtimespec), parent: node)
                    node.files.append(f)
                    out.files.append(f)
                }
            }
        }
        progress.add(files: files, bytes: bytes)
    }

    private func totalize(_ n: DirNode) {
        for c in n.children {
            totalize(c)
            n.size += c.size
            n.fileCount += c.fileCount
        }
    }

    func run(jobs: [ScanJob],
             onResult: @escaping (ScanJob, WalkOutput) -> Void,
             onFinish: @escaping () -> Void) {
        for job in jobs {
            queue.addOperation { [cancelFlag, progress] in
                if cancelFlag.isCancelled { return }
                let r = Walker.walk(path: job.path, inArtifact: job.inArtifact, progress: progress, cancel: cancelFlag)
                onResult(job, r)
            }
        }
        queue.addBarrierBlock { onFinish() }
    }

    func cancel() {
        cancelFlag.cancel()
        queue.cancelAllOperations()
    }

    /// Moves a finished subtree into its placeholder and updates the totals above it.
    /// Must run on the thread that owns the visible tree (the main thread in the app).
    static func graft(_ ph: DirNode, _ r: WalkOutput) {
        let src = r.node
        let dSize = src.size - ph.size
        let dCount = src.fileCount - ph.fileCount
        ph.children = src.children
        for c in ph.children { c.parent = ph }
        ph.files = src.files
        for f in ph.files { f.parent = ph }
        ph.size = src.size
        ph.fileCount = src.fileCount
        ph.unreadable = src.unreadable
        ph.pending = false
        var a = ph.parent
        while let n = a {
            n.size += dSize
            n.fileCount += dCount
            a = n.parent
        }
    }
}
