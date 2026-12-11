import Foundation
import Darwin

/// Deletes big folder trees without making the user wait.
///
/// Each item is first renamed into a hidden holding folder on the same volume, which is instant
/// however many files it holds, so it disappears from its tool's folder right away. The holding
/// folder is then emptied in the background on several threads, and leftovers from an earlier
/// launch are picked up again at start.
final class Deleter: @unchecked Sendable {
    static let shared = Deleter()

    private let lock = NSLock()
    private var pendingCount = 0
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "MacFreeUp.delete"
        q.maxConcurrentOperationCount = 8
        q.qualityOfService = .utility
        return q
    }()

    /// Called on the main thread whenever background deletion starts or finishes.
    var onChange: ((Bool) -> Void)?

    var isBusy: Bool { lock.lock(); defer { lock.unlock() }; return pendingCount > 0 }

    private static let holdingName = ".MacFreeUp-deleting"

    /// The holding folder for items on the same volume as `path`.
    private static func holdingFolder(for path: String) -> String? {
        let home = NSHomeDirectory()
        var a = stat(), b = stat()
        guard lstat(path, &a) == 0, lstat(home, &b) == 0 else { return nil }
        // Every path the app cleans is on the home volume; anything else is deleted in place.
        return a.st_dev == b.st_dev ? home + "/Library/Caches/" + holdingName : nil
    }

    /// Moves `path` out of the way and deletes it in the background. Throws if it can't be
    /// removed at all.
    func remove(_ path: String) throws {
        if let holding = Self.holdingFolder(for: path) {
            try? FileManager.default.createDirectory(atPath: holding, withIntermediateDirectories: true)
            let dest = holding + "/" + UUID().uuidString
            if rename(path, dest) == 0 {
                schedule(dest)
                return
            }
            // A read-only parent (Bazel, Go) blocks the rename; make it writable and retry.
            let parent = (path as NSString).deletingLastPathComponent
            chmod(parent, 0o755)
            if rename(path, dest) == 0 {
                schedule(dest)
                return
            }
        }
        try Self.removeNow(path)
    }

    /// Empties holding folders left by an earlier launch.
    func resumeLeftovers() {
        let holding = NSHomeDirectory() + "/Library/Caches/" + Self.holdingName
        for item in (try? FileManager.default.contentsOfDirectory(atPath: holding)) ?? [] {
            schedule(holding + "/" + item)
        }
    }

    private func schedule(_ path: String) {
        lock.lock()
        pendingCount += 1
        let first = pendingCount == 1
        lock.unlock()
        if first { notify(true) }
        queue.addOperation { [self] in
            // Split the tree a few levels down so the threads share the work.
            let parts = Self.split(path, levels: 3)
            let group = DispatchGroup()
            for p in parts {
                group.enter()
                queue.addOperation {
                    try? Self.removeNow(p)
                    group.leave()
                }
            }
            // Don't block a pool thread while the parts run.
            group.notify(queue: .global(qos: .utility)) { [self] in
                try? Self.removeNow(path)
                lock.lock()
                pendingCount -= 1
                let last = pendingCount == 0
                lock.unlock()
                if last { notify(false) }
            }
        }
    }

    private func notify(_ busy: Bool) {
        DispatchQueue.main.async { self.onChange?(busy) }
    }

    /// Subfolders `levels` deep (and shallower folders that have no deeper ones).
    private static func split(_ path: String, levels: Int) -> [String] {
        guard levels > 0 else { return [path] }
        chmod(path, 0o755)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path), !names.isEmpty else { return [] }
        var out: [String] = []
        for n in names {
            let p = path + "/" + n
            var st = stat()
            guard lstat(p, &st) == 0 else { continue }
            if (st.st_mode & S_IFMT) == S_IFDIR {
                out += split(p, levels: levels - 1)
            } else {
                out.append(p)
            }
        }
        return out
    }

    /// Removes a file or folder now, making read-only folders writable if needed
    /// (Bazel and Go mark their output trees read-only).
    static func removeNow(_ path: String) throws {
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            var st = stat()
            guard lstat(path, &st) == 0 else { return }
            _ = Tools.run("/bin/chmod", ["-R", "u+w", path], timeout: 600)
            try FileManager.default.removeItem(atPath: path)
        }
    }
}
