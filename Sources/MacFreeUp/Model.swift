import Foundation
import Darwin

/// A folder in the scanned tree. Sizes are allocated bytes on disk (what `du` reports),
/// and include everything below the folder.
final class DirNode: Identifiable, Hashable, @unchecked Sendable {
    let name: String
    weak var parent: DirNode?
    var children: [DirNode] = []
    /// Only files at or above `Walker.bigFileThreshold` are kept individually.
    var files: [FileItem] = []
    var size: Int64 = 0
    var fileCount: Int = 0
    var mtime: Date = .distantPast
    var artifact: ArtifactKind?
    var unreadable = false
    var skipped = false
    var pending = false
    var removed = false

    init(name: String, parent: DirNode?) {
        self.name = name
        self.parent = parent
    }

    /// The root node's name is its full path.
    var path: String {
        guard let parent else { return name }
        let p = parent.path
        return p.hasSuffix("/") ? p + name : p + "/" + name
    }

    /// True if this folder or any folder above it was deleted.
    var isGone: Bool {
        var n: DirNode? = self
        while let x = n {
            if x.removed { return true }
            n = x.parent
        }
        return false
    }

    /// From the root down to this node.
    var ancestors: [DirNode] {
        var r: [DirNode] = []
        var n: DirNode? = self
        while let x = n { r.append(x); n = x.parent }
        return r.reversed()
    }

    /// Newest modification time of this folder or its direct subfolders: a cheap "last used" signal.
    var lastActivity: Date { children.reduce(mtime) { max($0, $1.mtime) } }

    /// Bytes in this folder not covered by subfolders or individually listed big files.
    var looseSize: Int64 {
        size - children.reduce(0) { $0 + $1.size } - files.reduce(0) { $0 + $1.size }
    }
    var looseCount: Int {
        fileCount - children.reduce(0) { $0 + $1.fileCount } - files.count
    }

    var projectName: String { parent?.name ?? name }
    var projectPath: String { parent?.path ?? path }
    var kindName: String { artifact?.rawValue ?? "" }

    static func == (a: DirNode, b: DirNode) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}

final class FileItem: Identifiable, Hashable, @unchecked Sendable {
    let name: String
    let size: Int64
    let mtime: Date
    weak var parent: DirNode?
    var removed = false

    init(name: String, size: Int64, mtime: Date, parent: DirNode?) {
        self.name = name
        self.size = size
        self.mtime = mtime
        self.parent = parent
    }

    var folderPath: String { parent?.path ?? "" }
    var path: String { folderPath + "/" + name }
    var isGone: Bool { removed || (parent?.isGone ?? true) }

    static func == (a: FileItem, b: FileItem) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}

/// Folders that build tools recreate on their own.
enum ArtifactKind: String, CaseIterable {
    case rustTarget = "Rust target"
    case nodeModules = "node_modules"
    case pythonVenv = "Python venv"
    case nextBuild = "Next.js .next"
    case swiftBuild = "Swift .build"
    case xcodeDerivedData = "Xcode DerivedData"

    /// `path` is only evaluated for candidate names, so this is cheap to call for every folder.
    static func detect(name: String, path: () -> String) -> ArtifactKind? {
        switch name {
        case "target", "node_modules", ".venv", "venv", ".next", ".build", "DerivedData": break
        default: return nil
        }
        let p = path()
        let parent = (p as NSString).deletingLastPathComponent
        func has(_ f: String) -> Bool { access(f, F_OK) == 0 }
        switch name {
        case "target": return has(parent + "/Cargo.toml") ? .rustTarget : nil
        case "node_modules": return .nodeModules
        case ".venv", "venv": return has(p + "/pyvenv.cfg") ? .pythonVenv : nil
        case ".next": return has(parent + "/package.json") ? .nextBuild : nil
        case ".build": return has(parent + "/Package.swift") ? .swiftBuild : nil
        case "DerivedData": return .xcodeDerivedData
        default: return nil
        }
    }
}

enum SearchHit: Identifiable {
    case dir(DirNode)
    case file(FileItem)

    var id: ObjectIdentifier {
        switch self {
        case .dir(let d): ObjectIdentifier(d)
        case .file(let f): ObjectIdentifier(f)
        }
    }
    var name: String {
        switch self { case .dir(let d): d.name; case .file(let f): f.name }
    }
    var size: Int64 {
        switch self { case .dir(let d): d.size; case .file(let f): f.size }
    }
    var path: String {
        switch self { case .dir(let d): d.path; case .file(let f): f.path }
    }
    var parentPath: String {
        switch self { case .dir(let d): d.parent?.path ?? ""; case .file(let f): f.folderPath }
    }
    var isGone: Bool {
        switch self { case .dir(let d): d.isGone; case .file(let f): f.isGone }
    }
}

enum Fmt {
    private static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()
    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f
    }()

    static func size(_ b: Int64) -> String { bytes.string(fromByteCount: max(b, 0)) }
    static func ago(_ d: Date) -> String {
        d == .distantPast ? "—" : relative.localizedString(for: d, relativeTo: Date())
    }
    static func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n.formatted()) files" }

    /// Short label for a folder: "~" for home, otherwise its own name.
    static func shortName(_ p: String) -> String {
        p == NSHomeDirectory() ? "~" : (p as NSString).lastPathComponent
    }

    static func tilde(_ p: String) -> String {
        let h = NSHomeDirectory()
        return p.hasPrefix(h) ? "~" + p.dropFirst(h.count) : p
    }
}

/// Case-insensitive (ASCII) substring match on UTF-8 bytes. Much faster than
/// `localizedCaseInsensitiveContains` when filtering hundreds of thousands of names.
/// `needle` must already be lowercased.
func nameMatches(_ name: String, _ needle: [UInt8]) -> Bool {
    let n = needle.count
    if n == 0 { return true }
    var s = name
    return s.withUTF8 { hay in
        if hay.count < n { return false }
        @inline(__always) func lower(_ c: UInt8) -> UInt8 { (c >= 65 && c <= 90) ? c &+ 32 : c }
        let first = needle[0]
        var i = 0
        let last = hay.count - n
        while i <= last {
            if lower(hay[i]) == first {
                var j = 1
                while j < n && lower(hay[i + j]) == needle[j] { j += 1 }
                if j == n { return true }
            }
            i += 1
        }
        return false
    }
}
