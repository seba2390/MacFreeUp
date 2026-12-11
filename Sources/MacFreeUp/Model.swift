import Foundation
import Darwin

/// A folder in the scanned tree. Sizes are allocated bytes on disk (what `du` reports),
/// and include everything below the folder.
///
/// Scan workers build nodes privately and hand them to the main thread, which owns every node
/// that is part of the visible tree.
final class DirNode: Identifiable, Hashable, @unchecked Sendable {
    let name: String
    weak var parent: DirNode?
    var children: [DirNode] = []
    /// Only files at or above the big-file threshold are kept individually.
    var files: [FileItem] = []
    var size: Int64 = 0
    var fileCount: Int = 0
    var mtime: Date = .distantPast
    var artifact: ArtifactKind?
    var unreadable = false
    /// Not scanned: another volume, a cloud mount or a system mount point.
    var skipped = false
    /// Not opened because macOS would ask for permission (Desktop, other apps' data, …).
    var isProtected = false
    /// At the depth limit: the size is measured but the contents aren't listed.
    var truncated = false
    /// At the depth limit with measuring turned off: size unknown.
    var unmeasured = false
    /// Scan jobs still adding to this folder.
    var pendingJobs = 0
    /// Part of the visible tree (main thread only).
    var attached = false
    var removed = false
    /// Build folders found below the depth limit aren't part of the tree. They carry their own
    /// path, and `owner` is the tree folder whose size includes them.
    var fixedPath: String?
    weak var owner: DirNode?

    init(name: String, parent: DirNode?) {
        self.name = name
        self.parent = parent
    }

    var pending: Bool { pendingJobs > 0 }

    /// The root node's name is its full path.
    var path: String {
        if let fixedPath { return fixedPath }
        guard let parent else { return name }
        let p = parent.path
        return p.hasSuffix("/") ? p + name : p + "/" + name
    }

    /// The folder above this one in the tree, or the tree folder that contains it.
    var container: DirNode? { parent ?? owner }

    /// True if this folder or any folder above it was deleted.
    var isGone: Bool {
        var n: DirNode? = self
        while let x = n {
            if x.removed { return true }
            n = x.container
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

    var projectName: String { ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent }
    var projectPath: String { (path as NSString).deletingLastPathComponent }
    var kindName: String { artifact?.rawValue ?? "" }

    static func == (a: DirNode, b: DirNode) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}

final class FileItem: Identifiable, Hashable, @unchecked Sendable {
    let name: String
    let size: Int64
    let mtime: Date
    weak var parent: DirNode?
    /// Path below `parent`, for files found beyond the depth limit.
    let subdir: String?
    var removed = false

    init(name: String, size: Int64, mtime: Date, parent: DirNode?, subdir: String? = nil) {
        self.name = name
        self.size = size
        self.mtime = mtime
        self.parent = parent
        self.subdir = subdir
    }

    var folderPath: String {
        let p = parent?.path ?? ""
        return subdir.map { p + "/" + $0 } ?? p
    }
    var path: String { folderPath + "/" + name }
    /// Name as shown inside its tree folder.
    var displayName: String { subdir.map { $0 + "/" + name } ?? name }
    var isGone: Bool { removed || (parent?.isGone ?? true) }

    static func == (a: FileItem, b: FileItem) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}

/// Folders that build tools recreate on their own.
enum ArtifactKind: String, CaseIterable {
    case rustTarget = "Rust target"
    case nodeModules = "node_modules"
    case pythonVenv = "Python venv"
    case pythonTox = "Python tox/nox"
    case nextBuild = "Next.js .next"
    case nuxtBuild = "Nuxt .nuxt"
    case svelteKit = "SvelteKit"
    case jsCache = "JS tool cache"
    case swiftBuild = "Swift .build"
    case xcodeDerivedData = "Xcode DerivedData"
    case cocoaPods = "CocoaPods Pods"
    case gradleBuild = "Gradle build"
    case gradleCache = "Gradle .gradle"
    case mavenTarget = "Maven target"
    case dartTool = "Dart .dart_tool"
    case zigCache = "Zig cache"
    case elixirBuild = "Elixir _build"
    case haskellStack = "Haskell .stack-work"
    case terraform = "Terraform .terraform"
    case cmakeBuild = "CMake build"

    static let candidateNames: Set<String> = [
        "target", "node_modules", ".venv", "venv", ".tox", ".nox", ".next", ".nuxt", ".svelte-kit",
        ".turbo", ".parcel-cache", ".angular", ".build", "DerivedData", "Pods", "build", ".gradle",
        ".dart_tool", ".zig-cache", "zig-cache", "zig-out", "_build", ".stack-work", ".terraform",
        "cmake-build-debug", "cmake-build-release",
    ]

    /// `exists` checks a path relative to the folder that contains `name`. It's only called
    /// for candidate names, so this is cheap to call for every folder.
    static func detect(name: String, exists: (String) -> Bool) -> ArtifactKind? {
        guard candidateNames.contains(name) else { return nil }
        switch name {
        case "target":
            if exists("Cargo.toml") { return .rustTarget }
            return exists("pom.xml") ? .mavenTarget : nil
        case "node_modules": return .nodeModules
        case ".venv", "venv": return exists(name + "/pyvenv.cfg") ? .pythonVenv : nil
        case ".tox", ".nox": return .pythonTox
        case ".next": return exists("package.json") ? .nextBuild : nil
        case ".nuxt": return exists("package.json") ? .nuxtBuild : nil
        case ".svelte-kit": return .svelteKit
        case ".turbo", ".parcel-cache", ".angular": return exists("package.json") ? .jsCache : nil
        case ".build": return exists("Package.swift") ? .swiftBuild : nil
        case "DerivedData": return .xcodeDerivedData
        case "Pods": return exists("Podfile") ? .cocoaPods : nil
        case "build":
            return exists("build.gradle") || exists("build.gradle.kts") || exists("settings.gradle")
                || exists("settings.gradle.kts") ? .gradleBuild : nil
        case ".gradle":
            return exists("build.gradle") || exists("build.gradle.kts") || exists("settings.gradle")
                || exists("settings.gradle.kts") ? .gradleCache : nil
        case ".dart_tool": return exists("pubspec.yaml") ? .dartTool : nil
        case ".zig-cache", "zig-cache", "zig-out": return exists("build.zig") ? .zigCache : nil
        case "_build": return exists("mix.exs") ? .elixirBuild : nil
        case ".stack-work": return .haskellStack
        case ".terraform": return .terraform
        case "cmake-build-debug", "cmake-build-release": return .cmakeBuild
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
        switch self { case .dir(let d): (d.path as NSString).deletingLastPathComponent; case .file(let f): f.folderPath }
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

    /// "412k", "1.2M": short counts for tight spaces.
    static func count(_ n: Int) -> String {
        switch n {
        case ..<1_000: return "\(n)"
        case ..<100_000: return String(format: "%.1fk", Double(n) / 1_000)
        case ..<1_000_000: return "\(n / 1_000)k"
        default: return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }

    static func duration(_ s: Double) -> String {
        let t = Int(s)
        return t < 60 ? String(format: "%.1f s", s) : String(format: "%d:%02d", t / 60, t % 60)
    }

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
