import AppKit
import Darwin
import Observation

/// User preferences, saved in UserDefaults.
@Observable
final class AppSettings {
    /// 0 means no limit.
    static let unlimitedDepth = 0
    static let maxDepth = 15

    /// Folder levels below the scanned folder that are listed one by one. Deeper folders are only
    /// added up (or skipped, see `measureBeyondLimit`).
    var depthLimit: Int { didSet { save("depthLimit", depthLimit) } }
    var measureBeyondLimit: Bool { didSet { save("measureBeyondLimit", measureBeyondLimit) } }
    /// Skip folders macOS asks permission for, unless Full Disk Access is granted.
    var skipProtected: Bool { didSet { save("skipProtected", skipProtected) } }
    var fastScan: Bool { didSet { save("fastScan", fastScan) } }
    var bigFileMB: Int { didSet { save("bigFileMB", bigFileMB) } }
    /// AI coding sessions older than this many days can be cleaned.
    var sessionAgeDays: Int { didSet { save("sessionAgeDays", sessionAgeDays) } }

    init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "depthLimit": 6, "measureBeyondLimit": true, "skipProtected": true,
            "fastScan": true, "bigFileMB": 50, "sessionAgeDays": 30,
        ])
        depthLimit = d.integer(forKey: "depthLimit")
        measureBeyondLimit = d.bool(forKey: "measureBeyondLimit")
        skipProtected = d.bool(forKey: "skipProtected")
        fastScan = d.bool(forKey: "fastScan")
        bigFileMB = d.integer(forKey: "bigFileMB")
        sessionAgeDays = d.integer(forKey: "sessionAgeDays")
    }

    private func save(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }

    var depthDescription: String {
        depthLimit == Self.unlimitedDepth ? "No limit" : "\(depthLimit) level\(depthLimit == 1 ? "" : "s")"
    }

    var threads: Int {
        fastScan ? max(4, min(ProcessInfo.processInfo.activeProcessorCount, 12)) : 3
    }

    func scanOptions(hasFullDiskAccess: Bool) -> ScanOptions {
        var o = ScanOptions()
        o.depthLimit = depthLimit == Self.unlimitedDepth ? nil : max(1, depthLimit)
        o.measureBeyondLimit = measureBeyondLimit
        o.bigFileThreshold = Int64(bigFileMB) * 1024 * 1024
        o.threads = threads
        o.qos = fastScan ? .userInitiated : .utility
        o.skipPaths = Privacy.skipPaths
        if skipProtected && !hasFullDiskAccess {
            o.protectedPaths = Privacy.promptPaths
            o.protectedParents = Privacy.promptParents
        }
        return o
    }
}

/// macOS privacy protection (TCC).
enum Privacy {
    private static let home = NSHomeDirectory()

    /// Full Disk Access lets the app read everything without asking. The TCC database itself is
    /// only readable with it, and trying doesn't show a prompt.
    static func hasFullDiskAccess() -> Bool {
        let fd = open(home + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return false
    }

    /// Never opened: cloud-provider mounts (listing them can hit the network) and system mounts.
    static let skipPaths: Set<String> = [
        home + "/Library/CloudStorage",
        "/Volumes", "/System/Volumes", "/dev", "/private/var/vm", "/Network",
    ]

    /// Opening these makes macOS show a permission prompt.
    static let promptPaths: Set<String> = [
        home + "/Desktop", home + "/Documents", home + "/Downloads",
        home + "/Library/Mobile Documents",
        home + "/Pictures/Photos Library.photoslibrary",
        home + "/Library/Application Support/AddressBook",
        home + "/Library/Calendars", home + "/Library/Reminders",
    ]

    /// Every subfolder of these holds another app's data; each one asks
    /// "MacFreeUp would like to access data from other apps".
    static let promptParents: Set<String> = [
        home + "/Library/Containers",
        home + "/Library/Group Containers",
        home + "/Library/Daemon Containers",
    ]

    static func isPromptPath(_ path: String) -> Bool {
        if promptPaths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
        return promptParents.contains { path.hasPrefix($0 + "/") }
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}

