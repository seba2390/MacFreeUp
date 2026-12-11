import Foundation

/// A known location whose *contents* can be deleted safely because the owning app or tool
/// recreates them when needed.
struct CleanTarget: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let paths: [String]
    var note: String? = nil
    var size: Int64? = nil
    var blocked = false

    var existingPaths: [String] { paths.filter { FileManager.default.fileExists(atPath: $0) } }

    static func defaults() -> [CleanTarget] {
        let h = NSHomeDirectory()
        let caches = h + "/Library/Caches"
        let updaterLeftovers = ((try? FileManager.default.contentsOfDirectory(atPath: caches)) ?? [])
            .filter { $0.hasSuffix(".ShipIt") }
            .map { caches + "/" + $0 }

        return [
            CleanTarget(id: "trash", title: "Trash",
                        detail: "Files you have already moved to the Trash.",
                        symbol: "trash", paths: [h + "/.Trash"], note: "Can't be undone"),
            CleanTarget(id: "xcode", title: "Xcode build data",
                        detail: "DerivedData, device support files and simulator caches. Xcode rebuilds them.",
                        symbol: "hammer",
                        paths: [h + "/Library/Developer/Xcode/DerivedData",
                                h + "/Library/Developer/Xcode/iOS DeviceSupport",
                                h + "/Library/Developer/CoreSimulator/Caches"]),
            CleanTarget(id: "python", title: "Python package caches",
                        detail: "Packages downloaded by uv and pip. Re-downloaded on the next install.",
                        symbol: "shippingbox",
                        paths: [h + "/.cache/uv", caches + "/pip", h + "/.cache/pip"]),
            CleanTarget(id: "js", title: "JavaScript package caches",
                        detail: "npm, Yarn, pnpm and Bun download caches.",
                        symbol: "shippingbox",
                        paths: [h + "/.npm/_cacache", caches + "/Yarn", h + "/Library/pnpm/store",
                                h + "/.bun/install/cache"]),
            CleanTarget(id: "cargo", title: "Cargo download cache",
                        detail: "Downloaded crates and their unpacked sources. Cargo fetches them again when needed.",
                        symbol: "shippingbox",
                        paths: [h + "/.cargo/registry/cache", h + "/.cargo/registry/src"]),
            CleanTarget(id: "brew", title: "Homebrew downloads",
                        detail: "Installer files Homebrew keeps after installing packages.",
                        symbol: "mug", paths: [caches + "/Homebrew"]),
            CleanTarget(id: "go", title: "Go build cache",
                        detail: "Compiled Go packages. Rebuilt on the next build.",
                        symbol: "cube", paths: [caches + "/go-build"]),
            CleanTarget(id: "playwright", title: "Playwright browsers",
                        detail: "Browsers used for automated tests. Run `playwright install` to get them back.",
                        symbol: "theatermasks", paths: [caches + "/ms-playwright"]),
            CleanTarget(id: "browsers", title: "Browser caches",
                        detail: "Cached web content from Brave, Chrome, Edge and Firefox.",
                        symbol: "globe",
                        paths: [caches + "/BraveSoftware", caches + "/Google", caches + "/Microsoft Edge",
                                caches + "/Firefox"],
                        note: "Quit the browsers first"),
            CleanTarget(id: "updaters", title: "App update leftovers",
                        detail: "Old installers left behind by apps that update themselves.",
                        symbol: "arrow.down.app", paths: updaterLeftovers),
            CleanTarget(id: "logs", title: "Logs",
                        detail: "Diagnostic logs written by apps.",
                        symbol: "doc.plaintext", paths: [h + "/Library/Logs"]),
        ]
    }

    static func measure(_ paths: [String]) -> (bytes: Int64, blocked: Bool) {
        var total: Int64 = 0
        var blocked = false
        for p in paths {
            let r = Walker.quickSize(p)
            total += r.bytes
            if !r.readable { blocked = true }
        }
        return (total, blocked)
    }
}
