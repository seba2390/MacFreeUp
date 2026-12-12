import AppKit

/// Finds individual files and bundles that pile up around a Mac: download leftovers, installers,
/// screenshots, old tool versions and caches of removed apps. Everything is found from standard
/// macOS locations, never from paths specific to one Mac.
enum Clutter {
    private static let fm = FileManager.default
    private static let home = NSHomeDirectory()

    static func names(in dir: String) -> [String] {
        (try? fm.contentsOfDirectory(atPath: dir)) ?? []
    }

    static func modified(_ path: String) -> Date? {
        (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    static func isOlder(_ path: String, than days: Double) -> Bool {
        guard let m = modified(path) else { return false }
        return m < Date().addingTimeInterval(-days * 86_400)
    }

    private static func isRegularFile(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    private static func fileSize(_ path: String) -> Int64? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return Int64(st.st_size)
    }

    // MARK: Downloads

    struct DownloadLeftovers {
        var unfinished: [String] = []
        var hidden: [String] = []
        var duplicates: [String] = []
        var installers: [String] = []
    }

    static var downloadsFolder: String {
        fm.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? home + "/Downloads"
    }

    /// Suffixes browsers give a download while it's in progress.
    private static let partialSuffixes = [".crdownload", ".part", ".partial", ".download", ".opdownload"]
    /// Hidden temporary files named after the app writing them, e.g. `.com.google.Chrome.a1B2c3`.
    private static let tempPrefixes = [".com.", ".org.", ".net.", ".io.", ".app.", ".ai.", ".company.", ".dev.", ".co."]
    private static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    /// "Report (1).pdf", "Report(2).pdf": the copy a browser makes when the name is taken.
    private static let copyPattern = try! NSRegularExpression(pattern: #"^(.+?) ?\((\d{1,3})\)(\.[^.]+)?$"#)

    static func downloadLeftovers() -> DownloadLeftovers {
        let dir = downloadsFolder
        var r = DownloadLeftovers()
        let all = names(in: dir)
        let present = Set(all)
        for name in all {
            if name == ".DS_Store" || name == ".localized" || name == "Icon\r" { continue }
            let path = dir + "/" + name
            let hidden = name.hasPrefix(".")
            let partial = partialSuffixes.contains { name.lowercased().hasSuffix($0) }
                || (hidden && tempPrefixes.contains { name.hasPrefix($0) })
            if partial {
                // A download still running is written to all the time; leave anything recent.
                if isOlder(path, than: 1) { r.unfinished.append(path) }
                continue
            }
            if hidden {
                r.hidden.append(path)
                continue
            }
            if let original = originalName(of: name), present.contains(original),
               let a = fileSize(path), a > 0, a == fileSize(dir + "/" + original),
               fm.contentsEqual(atPath: path, andPath: dir + "/" + original) {
                r.duplicates.append(path)
                continue
            }
            if installerExtensions.contains((name as NSString).pathExtension.lowercased()) {
                r.installers.append(path)
            }
        }
        return r
    }

    /// "Report (1).pdf" → "Report.pdf".
    private static func originalName(of name: String) -> String? {
        let range = NSRange(name.startIndex..., in: name)
        guard let m = copyPattern.firstMatch(in: name, range: range),
              let base = Range(m.range(at: 1), in: name) else { return nil }
        let ext = Range(m.range(at: 3), in: name).map { String(name[$0]) } ?? ""
        return String(name[base]) + ext
    }

    // MARK: Screenshots

    /// Where macOS saves screenshots: the user's choice in the Screenshot app, else the Desktop.
    static var screenshotFolder: String {
        if let loc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !loc.isEmpty {
            let p = (loc as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { return p }
        }
        return fm.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? home + "/Desktop"
    }

    /// Screenshots and screen recordings older than `days`. macOS tags every capture it saves
    /// with a metadata attribute, which works whatever language the file names are in.
    static func screenshots(olderThan days: Double) -> [String] {
        let dir = screenshotFolder
        return names(in: dir).map { dir + "/" + $0 }.filter { p in
            isRegularFile(p) && isOlder(p, than: days)
                && getxattr(p, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, XATTR_NOFOLLOW) > 0
        }
    }

    // MARK: Apps and installers

    /// "Install macOS Sequoia.app" and friends, left in Applications after an upgrade.
    static func macOSInstallers() -> [String] {
        ["/Applications", home + "/Applications"].flatMap { dir in
            names(in: dir).filter { $0.hasPrefix("Install macOS") && $0.hasSuffix(".app") }.map { dir + "/" + $0 }
        }
    }

    // MARK: Developer leftovers

    /// Extension folders a VS Code–style editor marked obsolete after updating them. The editor
    /// lists them in `extensions/.obsolete` and only removes them later, if ever.
    static func obsoleteExtensions(in dirs: [String]) -> [String] {
        dirs.flatMap { dir -> [String] in
            guard let data = fm.contents(atPath: dir + "/.obsolete"),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
            return obj.keys.filter { !$0.contains("/") && !$0.hasPrefix(".") }.map { dir + "/" + $0 }
                .filter { fm.fileExists(atPath: $0) }
        }
    }

    /// Every version folder in `dir` except the newest and the one `launcher` (a symlink) points to.
    static func oldVersions(in dir: String, launcher: String? = nil) -> [String] {
        let versions = names(in: dir).filter { !$0.hasPrefix(".") && $0.first?.isNumber == true }
            .sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        guard versions.count > 1 else { return [] }
        var keep: Set<String> = [versions.last!]
        if let launcher, let target = try? fm.destinationOfSymbolicLink(atPath: launcher) {
            let resolved = URL(fileURLWithPath: target, relativeTo: URL(fileURLWithPath: launcher).deletingLastPathComponent())
                .standardizedFileURL.path
            if resolved.hasPrefix(dir + "/") {
                keep.insert(String(resolved.dropFirst(dir.count + 1).split(separator: "/").first ?? ""))
            }
        }
        return versions.filter { !keep.contains($0) }.map { dir + "/" + $0 }
    }

    /// zsh's completion dumps (`~/.zcompdump-<host>-<version>`); a new one appears for every
    /// host name and zsh version, and zsh rebuilds the one it needs.
    static func zshCompletionDumps() -> [String] {
        names(in: home).filter { $0.hasPrefix(".zcompdump") }.map { home + "/" + $0 }
    }

    /// Command links in the usual bin folders that point at something deleted, like `code` or
    /// `docker` after their apps were removed. Only folders the user can write to.
    static func brokenCommandLinks() -> [String] {
        let dirs: [String] = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/sbin",
                              home + "/.local/bin", home + "/bin"]
        var found: [String] = []
        for dir in dirs where access(dir, W_OK) == 0 {
            for name in names(in: dir) {
                let p = dir + "/" + name
                let isLink = (try? fm.destinationOfSymbolicLink(atPath: p)) != nil
                if isLink && !fm.fileExists(atPath: p) { found.append(p) }
            }
        }
        return found
    }

    /// Children of `dir` whose names match.
    static func children(of dir: String, where keep: (String) -> Bool) -> [String] {
        names(in: dir).filter(keep).map { dir + "/" + $0 }
    }
}
