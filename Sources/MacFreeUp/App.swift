import SwiftUI

@main
struct MacFreeUpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--benchmark"), i + 1 < args.count {
            Benchmark.run(path: (args[i + 1] as NSString).expandingTildeInPath)
            exit(0)
        }
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup("MacFreeUp") {
            ContentView()
                .environment(model)
                .frame(minWidth: 920, minHeight: 580)
        }
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Scan Home Folder") { model.startScan(path: NSHomeDirectory()) }
                    .keyboardShortcut("r")
                Button("Scan Folder…") { model.chooseAndScan() }
                    .keyboardShortcut("o")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// `MacFreeUp --benchmark <folder>`: scans without UI and prints a summary.
enum Benchmark {
    static func run(path: String) {
        let start = Date()
        let scanner = Scanner()
        let (out, jobs) = scanner.skeleton(rootPath: path)
        let lock = NSLock()
        var results: [(ScanJob, WalkOutput)] = []
        let done = DispatchSemaphore(value: 0)
        scanner.run(jobs: jobs, onResult: { job, r in
            lock.lock(); results.append((job, r)); lock.unlock()
        }, onFinish: { done.signal() })
        done.wait()
        var artifacts = out.artifacts
        var files = out.files
        var unreadable = out.unreadable
        for (job, r) in results {
            Scanner.graft(job.placeholder, r)
            artifacts += r.artifacts
            files += r.files
            unreadable += r.unreadable
        }
        let root = out.node
        let secs = Date().timeIntervalSince(start)
        print("Scanned \(path) in \(String(format: "%.1f", secs)) s with \(Scanner.maxThreads) threads")
        print("  \(root.fileCount) files, \(Fmt.size(root.size)), \(jobs.count) jobs, \(unreadable) unreadable folders")
        print("  Biggest folders:")
        for c in root.children.sorted(by: { $0.size > $1.size }).prefix(5) {
            print("    \(Fmt.size(c.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(c.name)")
        }
        let artTotal = artifacts.reduce(Int64(0)) { $0 + $1.size }
        print("  Build artifacts: \(artifacts.count) folders, \(Fmt.size(artTotal))")
        for a in artifacts.sorted(by: { $0.size > $1.size }).prefix(5) {
            print("    \(Fmt.size(a.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(a.kindName): \(Fmt.tilde(a.projectPath))")
        }
        print("  Files ≥ 50 MB: \(files.count)")
    }
}
