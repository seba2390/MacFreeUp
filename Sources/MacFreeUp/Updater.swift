import AppKit
import CryptoKit
import Foundation
import Observation

/// Updates, as in Pistachio: at launch (and twice a day while open) MacFreeUp asks GitHub for
/// the latest release. When it is newer, a prompt offers it; Update installs it in place, quits,
/// and a small helper opens the new version, which then shows what changed.
///
/// Everything that can fail runs while the app is still open: the download, its checksum and
/// moving the new version where the old one was. If anything fails, the old version stays.
/// - Installed by Homebrew: `brew upgrade --cask macfreeup`, so Homebrew stays in step.
/// - Otherwise (or if that did not bring the new version): the release zip is unpacked next to
///   the app and the two bundles are swapped.
@MainActor @Observable
final class Updater {
    enum Phase: Equatable {
        case idle
        case available(Release)
        case installing(Release, step: String, progress: Double?)
        case failed(Release, String)
        case upToDate          // after Check for Updates…, when there is nothing new
        case whatsNew(from: String, notes: String)
    }

    private(set) var phase: Phase = .idle
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var started = false

    nonisolated static let repo = "seba2390/MacFreeUp"
    nonisolated static let releasesPage = URL(string: "https://github.com/\(repo)/releases/latest")!
    private static let skippedKey = "skippedVersion"
    private static let lastRunKey = "lastRunVersion"
    nonisolated static let autoCheckKey = "checkForUpdates"

    /// This build's version. Debug builds may pretend to be older with
    /// `MACFREEUP_PRETEND_VERSION`, to see the prompt during development.
    nonisolated static var currentVersion: String {
        #if DEBUG
        if let v = ProcessInfo.processInfo.environment["MACFREEUP_PRETEND_VERSION"] { return v }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    init() {
        UserDefaults.standard.register(defaults: [Self.autoCheckKey: true])
    }

    /// At launch: shows what changed after an update, removes what an update left behind,
    /// and checks for a new version (now and every 12 hours) unless that is turned off.
    func start() {
        guard !started else { return }   // once, not per window
        started = true
        showWhatsNewIfUpdated()
        Task.detached(priority: .background) { Installer.cleanUp() }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }   // `swift run`
        Task { await check(manual: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 12 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(manual: false) }
        }
    }

    /// `manual`: from Check for Updates…; also offers a skipped version and says when there is
    /// nothing new or the check failed.
    func check(manual: Bool) async {
        if !manual {
            guard UserDefaults.standard.bool(forKey: Self.autoCheckKey) else { return }
            if case .idle = phase {} else { return }   // don't cover a prompt or install
        }
        do {
            let release = try await Release.fetchLatest()
            guard let release, Version.isNewer(release.version, than: Self.currentVersion) else {
                if manual { phase = .upToDate }
                return
            }
            if !manual && UserDefaults.standard.string(forKey: Self.skippedKey) == release.version { return }
            phase = .available(release)
            #if DEBUG
            if ProcessInfo.processInfo.environment["MACFREEUP_AUTO_UPDATE"] != nil { install(release) }   // end-to-end tests
            #endif
        } catch {
            if manual { phase = .failed(Release.placeholder, "Couldn't check for updates: \(error.localizedDescription)") }
        }
    }

    func later() { phase = .idle }

    func skip(_ release: Release) {
        UserDefaults.standard.set(release.version, forKey: Self.skippedKey)
        phase = .idle
    }

    func dismiss() { phase = .idle }

    func install(_ release: Release) {
        phase = .installing(release, step: "Preparing…", progress: nil)
        Task.detached(priority: .userInitiated) {
            do {
                let relaunch = try await Installer.install(release) { step, progress in
                    Task { @MainActor in self.phase = .installing(release, step: step, progress: progress) }
                }
                await MainActor.run {
                    self.phase = .installing(release, step: "Restarting…", progress: nil)
                    do {
                        try Installer.relaunch(relaunch)
                        NSApp.terminate(nil)
                    } catch {
                        self.phase = .failed(release, error.localizedDescription)
                    }
                }
            } catch {
                await MainActor.run { self.phase = .failed(release, error.localizedDescription) }
            }
        }
    }

    /// Once after an update: the changelog sections between the version that ran last and this one.
    private func showWhatsNewIfUpdated() {
        let current = Self.currentVersion
        let last = UserDefaults.standard.string(forKey: Self.lastRunKey)
        UserDefaults.standard.set(current, forKey: Self.lastRunKey)
        guard let last, Version.isNewer(current, than: last),
              let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let changelog = try? String(contentsOf: url, encoding: .utf8),
              let notes = Changelog.notes(in: changelog, after: last, upTo: current)
        else { return }
        phase = .whatsNew(from: last, notes: notes)
    }
}

// MARK: - Releases

struct Release: Equatable, Sendable {
    var version: String
    var notes: String
    var page: URL
    var zip: Asset?
    var checksum: Asset?

    struct Asset: Equatable, Sendable {
        var name: String
        var url: URL
        var size: Int64
    }

    static let placeholder = Release(version: "", notes: "", page: Updater.releasesPage)

    /// The release's file name: one universal app for Apple Silicon and Intel.
    static func zipName(_ version: String) -> String { "MacFreeUp-v\(version)-macos-universal.zip" }

    /// GitHub's latest release: one request, with nothing about the user. Drafts and
    /// pre-releases are not offered. Debug builds may read `MACFREEUP_UPDATE_FEED` (a URL of a
    /// file in the same format) instead, to test updates without publishing a release.
    static func fetchLatest() async throws -> Release? {
        var url = URL(string: "https://api.github.com/repos/\(Updater.repo)/releases/latest")!
        #if DEBUG
        if let feed = ProcessInfo.processInfo.environment["MACFREEUP_UPDATE_FEED"], let u = URL(string: feed) { url = u }
        #endif
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacFreeUp/\(Updater.currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 { return nil }   // no release yet
            guard http.statusCode == 200 else { throw UpdateError("GitHub answered \(http.statusCode).") }
        }
        guard data.count < 1_000_000 else { throw UpdateError("The answer from GitHub was too large.") }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> Release? {
        struct JSONRelease: Decodable {
            var tag_name: String
            var body: String?
            var html_url: URL
            var draft: Bool
            var prerelease: Bool
            var assets: [JSONAsset]
        }
        struct JSONAsset: Decodable {
            var name: String
            var browser_download_url: URL
            var size: Int64
        }
        let r = try JSONDecoder().decode(JSONRelease.self, from: data)
        guard !r.draft, !r.prerelease else { return nil }
        let version = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
        func asset(_ name: String) -> Asset? {
            r.assets.first { $0.name == name }.map { Asset(name: $0.name, url: $0.browser_download_url, size: $0.size) }
        }
        // The notes end where the release's install instructions start.
        var notes = r.body ?? ""
        if let install = notes.range(of: "\n## Install") { notes = String(notes[..<install.lowerBound]) }
        return Release(version: version, notes: notes.trimmingCharacters(in: .whitespacesAndNewlines), page: r.html_url,
                       zip: asset(zipName(version)), checksum: asset(zipName(version) + ".sha256"))
    }
}

enum Version {
    /// Whether `candidate` is newer than `current` (`major.minor.patch`; a pre-release suffix
    /// or anything unparsable is never newer).
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = parse(candidate), let b = parse(current) else { return false }
        return a.lexicographicallyPrecedes(b) == false && a != b
    }

    static func parse(_ s: String) -> [Int]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == 3 ? numbers : nil
    }
}

enum Changelog {
    /// Every section of `changelog` newer than `after` and not newer than `upTo`, newest first,
    /// with its heading as `## MacFreeUp x.y.z`; nil when there is none.
    static func notes(in changelog: String, after: String, upTo: String) -> String? {
        var out: [String] = []
        var current: (version: String, lines: [String])?
        func flush() {
            guard let c = current else { return }
            let body = c.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if Version.isNewer(c.version, than: after), !Version.isNewer(c.version, than: upTo), !body.isEmpty {
                out.append("## MacFreeUp \(c.version)\n\n" + body)
            }
        }
        for line in changelog.components(separatedBy: "\n") {
            if line.hasPrefix("## [") {
                flush()
                let version = line.dropFirst(4).prefix { $0 != "]" }
                current = (String(version), [])
            } else if line.hasPrefix("[") && line.contains("]: http") {
                continue   // link definitions
            } else {
                current?.lines.append(line)
            }
        }
        flush()
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }
}

struct UpdateError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// MARK: - Installing

enum Installer {
    struct Relaunch {
        var app: URL
        /// The replaced version, deleted once the app has quit.
        var remove: URL?
    }

    /// The app bundle this process runs from.
    static var appURL: URL { Bundle.main.bundleURL.resolvingSymlinksInPath() }

    /// Homebrew, when it installed this copy: only the copy in the cask's Applications folder,
    /// since `brew upgrade` would update that one and leave any other copy as it is.
    static var brew: URL? {
        let dir = appURL.deletingLastPathComponent().path
        guard dir == "/Applications" || dir == NSHomeDirectory() + "/Applications" else { return nil }
        for prefix in ["/opt/homebrew", "/usr/local"] {
            let brew = prefix + "/bin/brew"
            if FileManager.default.isExecutableFile(atPath: brew),
               FileManager.default.fileExists(atPath: prefix + "/Caskroom/macfreeup") {
                return URL(fileURLWithPath: brew)
            }
        }
        return nil
    }

    static func install(_ release: Release, progress: @escaping @Sendable (String, Double?) -> Void) async throws -> Relaunch {
        let app = appURL
        guard app.pathExtension == "app" else { throw UpdateError("MacFreeUp isn't running from an app bundle.") }
        if let brew {
            progress("Updating with Homebrew…", nil)
            do {
                try run(brew.path, ["upgrade", "--cask", "macfreeup"], timeout: 600,
                        environment: ["HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_AUTO_UPDATE": "1",
                                      "PATH": brew.deletingLastPathComponent().path + ":/usr/bin:/bin:/usr/sbin:/sbin"])
            } catch {
                // Falls back to the download below.
            }
            if bundleVersion(app) == release.version { return Relaunch(app: app, remove: nil) }
        }

        guard let zip = release.zip else { throw UpdateError("The release has no app for macOS.") }
        let parent = app.deletingLastPathComponent()
        // Next to the app, so the swap is a rename on the same disk.
        let stage = parent.appendingPathComponent(".MacFreeUp-\(release.version).update")
        let fm = FileManager.default
        try? fm.removeItem(at: stage)
        do {
            try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        } catch {
            throw UpdateError("MacFreeUp can't write to \(parent.path). Download the update instead.")
        }
        defer { try? fm.removeItem(at: stage) }

        let file = stage.appendingPathComponent(zip.name)
        try await download(zip, to: file, progress: progress)
        if let checksum = release.checksum {
            progress("Checking the download…", nil)
            let (data, _) = try await URLSession.shared.data(from: checksum.url)
            let expected = String(decoding: data, as: UTF8.self).split(separator: " ").first.map(String.init) ?? ""
            let actual = SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
            guard expected.lowercased() == actual else { throw UpdateError("The download is damaged (its checksum doesn't match). Please try again.") }
        }

        progress("Installing…", nil)
        try run("/usr/bin/ditto", ["-x", "-k", file.path, stage.path], timeout: 300)
        let newApp = stage.appendingPathComponent("MacFreeUp.app")
        let found = bundleVersion(newApp)
        guard found == release.version else {
            throw UpdateError("The download holds \(found.map { "version \($0)" } ?? "no app") instead of MacFreeUp \(release.version).")
        }
        // Downloaded by the app, not a browser, so it isn't quarantined; but make sure.
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path], timeout: 60)
        let old = parent.appendingPathComponent(".MacFreeUp-\(Updater.currentVersion).old.app")
        try? fm.removeItem(at: old)
        do { try fm.moveItem(at: app, to: old) } catch { throw UpdateError("Moving the old version: \(error.localizedDescription)") }
        do {
            try fm.moveItem(at: newApp, to: app)
        } catch {
            try? fm.moveItem(at: old, to: app)
            throw UpdateError("Moving the new version in place: \(error.localizedDescription)")
        }
        return Relaunch(app: app, remove: old)
    }

    /// Opens the new version once this process has exited: a helper that outlives the app waits
    /// for it, deletes the replaced version, and opens the app. Call it right before quitting.
    static func relaunch(_ r: Relaunch) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Positional parameters: nothing in a path is read by the shell.
        p.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; [ -n "$3" ] && rm -rf -- "$3"; exec /usr/bin/open -- "$2""#,
                       "macfreeup-relaunch", String(ProcessInfo.processInfo.processIdentifier), r.app.path, r.remove?.path ?? ""]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    /// Removes what an interrupted update left next to the app.
    static func cleanUp() {
        let parent = appURL.deletingLastPathComponent()
        guard appURL.pathExtension == "app",
              let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path) else { return }
        for name in names where name.hasPrefix(".MacFreeUp-") && (name.hasSuffix(".update") || name.hasSuffix(".old.app")) {
            try? FileManager.default.removeItem(at: parent.appendingPathComponent(name))
        }
    }

    static func bundleVersion(_ app: URL) -> String? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist["CFBundleShortVersionString"] as? String
    }

    private static func download(_ asset: Release.Asset, to file: URL, progress: @escaping @Sendable (String, Double?) -> Void) async throws {
        let total = Double(max(asset.size, 1))
        progress("Downloading…", 0)
        let (bytes, response) = try await URLSession.shared.bytes(from: asset.url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw UpdateError("Downloading the update failed (\(http.statusCode)).")
        }
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var buffer = Data()
        buffer.reserveCapacity(1 << 16)
        var received: Int64 = 0
        var reported = Date.distantPast
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 1 << 16 {
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if Date().timeIntervalSince(reported) > 0.1 {
                    reported = Date()
                    progress("Downloading…", min(Double(received) / total, 1))
                }
            }
        }
        try handle.write(contentsOf: buffer)
        progress("Downloading…", 1)
    }

    /// Runs a program and waits for it, throwing with its output when it fails.
    @discardableResult
    static func run(_ program: String, _ args: [String], timeout: TimeInterval, environment: [String: String]? = nil) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: program)
        p.arguments = args
        if let environment { p.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let deadline = Date().addingTimeInterval(timeout)
        let collected = OutputCollector(out.fileHandleForReading)
        while p.isRunning {
            if Date() > deadline { p.terminate(); throw UpdateError("\((program as NSString).lastPathComponent) took too long.") }
            Thread.sleep(forTimeInterval: 0.1)
        }
        let text = collected.finish()
        guard p.terminationStatus == 0 else {
            let tail = text.split(separator: "\n").suffix(3).joined(separator: "\n")
            throw UpdateError("\((program as NSString).lastPathComponent) failed: \(tail)")
        }
        return text
    }
}

/// Reads a pipe while the program runs, so a chatty program never blocks on a full pipe.
private final class OutputCollector: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    private let handle: FileHandle

    init(_ handle: FileHandle) {
        self.handle = handle
        handle.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard let self, !chunk.isEmpty else { return }
            self.lock.lock(); self.data.append(chunk); self.lock.unlock()
        }
    }

    func finish() -> String {
        handle.readabilityHandler = nil
        let rest = handle.readDataToEndOfFile()
        lock.lock(); defer { lock.unlock() }
        data.append(rest)
        return String(decoding: data, as: UTF8.self)
    }
}
