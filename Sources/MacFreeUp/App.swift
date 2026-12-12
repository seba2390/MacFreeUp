import SwiftUI

@main
struct MacFreeUpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var updater = Updater()

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--benchmark"), i + 1 < args.count {
            let depth = args.firstIndex(of: "--depth").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil }
            Benchmark.run(path: (args[i + 1] as NSString).expandingTildeInPath, depth: depth)
            exit(0)
        }
        if args.contains("--list-targets") {
            Benchmark.listTargets()
            exit(0)
        }
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup("MacFreeUp") {
            ContentView()
                .environment(model)
                .environment(updater)
                .frame(minWidth: 980, minHeight: 620)
                .task { updater.start() }
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await updater.check(manual: true) } }
                    .disabled({ if case .installing = updater.phase { return true } else { return false } }())
            }
            CommandGroup(after: .newItem) {
                Button("Scan Home Folder") { model.startScan(path: NSHomeDirectory()) }
                    .keyboardShortcut("r")
                Button("Scan Folder…") { model.chooseAndScan() }
                    .keyboardShortcut("o")
                Button("Stop Scan") { model.cancelScan() }
                    .keyboardShortcut(".")
                    .disabled(!model.isScanning)
                Divider()
                Button("Re-measure Caches") { model.rediscoverTargets() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// `MacFreeUp --list-targets`: measures every installed clean target and prints it.
/// `MacFreeUp --benchmark <folder> [--depth N]`: scans without UI and prints a summary.
/// Folders macOS asks permission for are skipped, as in the app's default settings.
enum Benchmark {
    static func listTargets() {
        let start = Date()
        let all = CleanTarget.catalog(sessionAgeDays: AppSettings().sessionAgeDays)
        let installed = all.filter(\.isInstalled)
        var rows: [(CleanTarget, CleanTarget.Measurement)] = []
        let lock = NSLock()
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.concurrentPerform(iterations: installed.count) { i in
            let t0 = Date()
            let r = CleanTarget.measure(installed[i])
            let dt = Date().timeIntervalSince(t0)
            if dt > 1 { print("  slow: \(installed[i].id) took \(String(format: "%.1f", dt)) s") }
            lock.lock(); rows.append((installed[i], r)); lock.unlock()
        }
        for c in CleanCategory.allCases {
            print(c.rawValue)
            for (t, r) in rows.filter({ $0.0.category == c }).sorted(by: { $0.1.bytes > $1.1.bytes }) {
                let size = r.unavailable ?? (r.blocked ? "blocked" : (r.partial ? "≥ " : "") + Fmt.size(r.bytes))
                print("  \(size.padding(toLength: 22, withPad: " ", startingAt: 0)) \(t.title)\(t.isSafe ? "" : "  [warning]")")
                if CommandLine.arguments.contains("--paths") {
                    for p in t.existingPaths { print("      " + Fmt.tilde(p)) }
                }
            }
        }
        print("\(installed.count) of \(all.count) targets installed, measured in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
    }

    static func run(path: String, depth: Int?) {
        let settings = AppSettings()
        var options = settings.scanOptions(hasFullDiskAccess: Privacy.hasFullDiskAccess())
        options.depthLimit = depth == 0 ? nil : depth
        options.protectedPaths = Privacy.promptPaths
        options.protectedParents = Privacy.promptParents
        let start = Date()
        let scanner = Scanner(options: options)
        let root = DirNode(name: path, parent: nil)
        root.attached = true
        root.pendingJobs = 1
        let done = DispatchSemaphore(value: 0)
        scanner.start(target: root, path: path) { done.signal() }
        done.wait()
        let tree = TreeAssembler()
        scanner.drain().forEach(tree.apply)
        let secs = Date().timeIntervalSince(start)
        print("Scanned \(path) in \(String(format: "%.2f", secs)) s with \(options.threads) threads, depth limit \(options.depthLimit.map(String.init) ?? "none")")
        print("  \(root.fileCount) files, \(Fmt.size(root.size)), \(tree.dirs.count) folders listed, \(tree.unreadable) unreadable, \(tree.protectedCount) protected skipped")
        print("  Biggest folders:")
        for c in root.children.sorted(by: { $0.size > $1.size }).prefix(5) {
            print("    \(Fmt.size(c.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(c.name)")
        }
        let artTotal = tree.artifacts.reduce(Int64(0)) { $0 + $1.size }
        print("  Build artifacts: \(tree.artifacts.count) folders, \(Fmt.size(artTotal))")
        for a in tree.artifacts.sorted(by: { $0.size > $1.size }).prefix(5) {
            print("    \(Fmt.size(a.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(a.kindName): \(Fmt.tilde(a.projectPath))")
        }
        print("  Files ≥ \(settings.bigFileMB) MB: \(tree.bigFiles.count)")
    }
}
