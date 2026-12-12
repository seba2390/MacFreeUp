import AppKit
import Security

/// Finds files that apps leave across ~/Library after they are deleted: support folders, caches,
/// logs, web storage, preferences, containers, launch agents. Results are grouped per app, one
/// clean target each, so every app's leftovers can be reviewed and removed on their own.
///
/// An item is a leftover only when no installed app or command-line tool owns it (by bundle ID,
/// vendor, signing team or name), it isn't Apple's, and nothing has written to it for three days.
enum Leftovers {
    private static let fm = FileManager.default
    private static let home = NSHomeDirectory()
    private static let lib = home + "/Library"
    /// Leave anything touched this recently: something still uses it.
    private static let quietDays: Double = 3

    // MARK: What is installed

    private struct Installed {
        var bundleIDs: Set<String> = []
        var vendors: Set<String> = []
        var teams: Set<String> = []
        var tokens: Set<String> = []
    }

    private static func installed() -> Installed {
        var r = Installed()
        func addBundleID(_ id: String) {
            let lower = id.lowercased()
            r.bundleIDs.insert(lower)
            // Web-app shortcuts (Chrome apps, Safari web apps) don't stand for their vendor's apps.
            if lower.contains(".app.") || lower.contains("webapp") { return }
            let parts = lower.split(separator: ".")
            if parts.count >= 3 { r.vendors.insert(parts.prefix(2).joined(separator: ".")) }
            for p in parts where !generic.contains(String(p)) { r.tokens.insert(normalize(String(p))) }
        }
        var apps: [String] = []
        for dir in ["/Applications", home + "/Applications", "/System/Applications", "/System/Applications/Utilities",
                    "/System/Library/CoreServices", "/System/Library/CoreServices/Applications", "/Applications/Setapp"] {
            for name in Clutter.names(in: dir) {
                let p = dir + "/" + name
                if name.hasSuffix(".app") { apps.append(p) }
                else if !name.hasPrefix("."), dir.hasSuffix("Applications") {
                    // Vendor folders like "/Applications/Microsoft Office".
                    apps += Clutter.names(in: p).filter { $0.hasSuffix(".app") }.map { p + "/" + $0 }
                }
            }
        }
        apps += NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }
        for app in Set(apps) {
            let appName = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
            r.tokens.insert(normalize(appName))
            // Each word too: "Autodesk Fusion" owns "Fusion 360 CAM".
            for w in appName.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where w.count >= 4 {
                r.tokens.insert(normalize(String(w)))
            }
            guard let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist") as? [String: Any] else { continue }
            if let id = info["CFBundleIdentifier"] as? String { addBundleID(id) }
            for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
                if let v = info[key] as? String { r.tokens.insert(normalize(v)) }
            }
            if !app.hasPrefix("/System/"), let team = teamID(app) { r.teams.insert(team) }
        }
        // Command-line tools own folders too (Jupyter, Docker, Homebrew packages, ...).
        let bins = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/bin", "/Library/TeX/texbin",
                    home + "/.local/bin", home + "/.cargo/bin", home + "/.bun/bin", home + "/.deno/bin",
                    home + "/go/bin", home + "/.pyenv/shims", home + "/.npm-global/bin", home + "/.volta/bin"]
        let brew = ["/opt/homebrew/Caskroom", "/opt/homebrew/Cellar", "/usr/local/Caskroom", "/usr/local/Cellar"]
        for dir in bins + brew {
            // fileExists follows links: a link to a deleted app doesn't count.
            for name in Clutter.names(in: dir) where fm.fileExists(atPath: dir + "/" + name) {
                r.tokens.insert(normalize(name))
            }
        }
        r.tokens = r.tokens.filter { $0.count >= 3 }
        return r
    }

    private static func teamID(_ path: String) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: Names

    /// Bundle-ID parts that say nothing about which app it is.
    private static let generic: Set<String> = [
        "com", "org", "net", "io", "app", "apps", "dev", "co", "ai", "us", "de", "fr", "uk", "me", "tv", "is",
        "mac", "macos", "osx", "desktop", "helper", "client", "agent", "launcher", "service", "services",
        "plugin", "extension", "widgetextension", "group", "shared", "private", "family", "installer",
        "stable", "beta", "nightly", "free", "pro", "lite", "the", "inc", "ltd", "llc", "gmbh",
        "data", "cache", "caches", "storage", "ini", "plist", "log", "logs", "settings", "prefs", "web",
        "update", "updater", "host", "asset", "assets", "gg",
    ]

    private static func normalize(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII })
    }

    /// "UBF8T346G9.com.microsoft.teams" → ("UBF8T346G9", "com.microsoft.teams"); "group.x.y" → (nil, "x.y").
    private static func split(_ name: String) -> (team: String?, rest: String) {
        var rest = name
        var team: String?
        if let dot = rest.firstIndex(of: "."), rest.distance(from: rest.startIndex, to: dot) == 10,
           rest[..<dot].allSatisfy({ $0.isUppercase || $0.isNumber }) {
            team = String(rest[..<dot])
            rest = String(rest[rest.index(after: dot)...])
        }
        if rest.hasPrefix("group.") { rest = String(rest.dropFirst(6)) }
        return (team, rest)
    }

    private static func isBundleLike(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && !s.contains(" ")
            && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
    }

    /// Standard folders of ~/Library itself, which belong to macOS.
    private static let systemLibraryFolders: Set<String> = [
        "Accessibility", "Accounts", "AppleMediaServices", "Application Scripts", "Application Support", "Assistant",
        "Assistants", "Audio", "Autosave Information", "Biome", "Caches", "Calendars", "CallServices", "CloudStorage",
        "ColorPickers", "Colors", "ColorSync", "Compositions", "Contacts", "ContainerManager", "Containers", "Cookies",
        "CoreFollowUp", "Daemon Containers", "DataDeliveryServices", "DES", "Developer", "DoNotDisturb",
        "DuetExpertCenter", "Favorites", "Finance", "FinanceBackup", "FontCollections", "Fonts", "FrontBoard",
        "GameKit", "Group Containers", "HomeKit", "HTTPStorages", "IdentityServices", "Input Methods",
        "IntelligencePlatform", "Intents", "Internet Plug-Ins", "Keyboard Layouts", "KeyboardServices", "Keychains",
        "LanguageModeling", "LaunchAgents", "LockdownMode", "Logs", "Mail", "MediaAnalysis", "Messages", "Metadata",
        "Mobile Documents", "ModularData", "News", "Passes", "PDF Services", "PersonalizationPortrait", "Photos",
        "PPM", "PreferencePanes", "Preferences", "Printers", "PrivateCloudCompute", "Python", "Reminders",
        "ResponseKit", "Safari", "SafariSafeBrowsing", "SafariSandboxBroker", "Saved Application State",
        "Saved Searches", "Screen Savers", "Scripts", "Services", "Sharing", "Shortcuts", "Sounds", "Speech",
        "Spelling", "Spotlight", "StatusKit", "Suggestions", "Translation", "Trial", "UnifiedAssetFramework",
        "Weather", "WebKit", "Workflows", "Movies", "Music", "Pictures", "Group%20Containers",
    ]

    /// Folders macOS keeps in Application Support, Caches and Logs under plain names.
    private static let systemNames: Set<String> = [
        "AddressBook", "Animoji", "App Store", "Automator", "CallHistoryDB", "CallHistoryTransactions", "CloudDocs",
        "ControlCenter", "CrashReporter", "DifferentialPrivacy", "DiskImages", "FaceTime", "FileProvider", "iCloud",
        "Instruments", "Knowledge", "Music", "SESStorage", "Spotlight", "TV", "Caches", "MobileSync", "Dock",
        "Assistant", "Baseband", "CoreSimulator", "DiagnosticReports", "PhotosSearch", "PhotosUpgrade", "Siri",
        "SiriTTSService", "PrivacyPreservingMeasurement", "GameKit", "GeoServices", "PassKit", "FamilyCircle",
        "CloudKit", "Accounts", "Books", "Photos", "Mail", "Safari", "Maps", "Preview", "Quick Look", "default",
        "ssu", "Databases", "WebPush", "Python Entry Points", "Homebrew", "DiscRecording", "fsck_hfs", "fsck_apfs",
        "install", "wifi", "system", "SoftwareUpdate", "AppleIntelligence",
    ]

    /// Folders of tools that usually live inside a Python, Node or TeX install the app can't
    /// see, and can hold settings worth keeping (Jupyter kernels).
    private static let toolFolders: Set<String> = ["jupyter", "python", "texlive", "ipython", "matplotlib", "pip", "pnpm", "node"]

    /// Bundle-ID prefixes of macOS parts that don't carry "apple" in the name: printing,
    /// Shortcuts, Swift, WebKit.
    private static let systemVendors = ["org.cups.", "is.workflow.", "org.swift.", "org.webkit.", "com.apple."]

    private static func isSystem(_ name: String) -> Bool {
        let lower = name.lowercased()
        if toolFolders.contains(lower) { return true }
        let rest = split(name).rest.lowercased() + "."
        if systemVendors.contains(where: { rest.hasPrefix($0) }) { return true }
        if lower.contains("apple") || systemNames.contains(name) || name.hasPrefix(".") { return true }
        // Apple's daemons and agents use plain lower-case names: "contactsd", "icloudmailagent".
        if !name.contains("."), name == lower, lower.hasSuffix("d") || lower.hasSuffix("agent") { return true }
        if name.hasPrefix("default.store") { return true }
        return false
    }

    private static func isOwned(_ name: String, by r: Installed) -> Bool {
        let (team, rest) = split(name)
        if let team, r.teams.contains(team) { return true }
        if isBundleLike(rest) {
            var parts = rest.lowercased().split(separator: ".").map(String.init)
            if parts.count >= 2, r.vendors.contains(parts.prefix(2).joined(separator: ".")) { return true }
            while parts.count >= 2 {
                let id = parts.joined(separator: ".")
                if r.bundleIDs.contains(id) { return true }
                if parts.count >= 3, NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil { return true }
                parts.removeLast()
            }
            // A full bundle ID names one app: it is installed only if found above. Short IDs
            // ("com.qtproject") fall back to names.
            if rest.split(separator: ".").count >= 3 { return false }
            return rest.split(separator: ".").contains { p in
                !generic.contains(p.lowercased()) && matchesToken(normalize(String(p)), r)
            }
        }
        return matchesToken(normalize(rest), r)
    }

    private static func matchesToken(_ n: String, _ r: Installed) -> Bool {
        if n.count < 3 || r.tokens.contains(n) { return true }
        guard n.count >= 5 else { return false }
        // "BraveSoftware" belongs to Brave, "Antigravity" to "Antigravity IDE".
        return r.tokens.contains { $0.count >= 5 && (n.contains($0) || $0.contains(n)) }
    }

    // MARK: Finding

    private struct Item {
        let path: String
        let name: String
    }

    /// True if no file in the item (looking up to three levels in) changed recently. Folder
    /// dates are ignored: clearing caches inside a folder updates them.
    private static func isQuiet(_ path: String) -> Bool {
        let cutoff = Date().addingTimeInterval(-quietDays * 86_400)
        var budget = 3000
        func quiet(_ p: String, depth: Int) -> Bool {
            var st = stat()
            guard lstat(p, &st) == 0 else { return true }
            if (st.st_mode & S_IFMT) != S_IFDIR {
                return Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)) < cutoff
            }
            guard depth < 3 else { return true }
            // Finder writes .DS_Store whenever someone just looks at a folder.
            for name in Clutter.names(in: p) where name != ".DS_Store" {
                budget -= 1
                if budget < 0 { return true }
                if !quiet(p + "/" + name, depth: depth + 1) { return false }
            }
            return true
        }
        return quiet(path, depth: 0)
    }

    /// Launch agents whose program no longer exists.
    private static func orphanedLaunchAgents() -> [Item] {
        let dir = lib + "/LaunchAgents"
        return Clutter.names(in: dir).filter { $0.hasSuffix(".plist") && !isSystem($0) }.compactMap { name in
            let path = dir + "/" + name
            guard let plist = NSDictionary(contentsOfFile: path) as? [String: Any] else { return nil }
            let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
            guard let program, program.hasPrefix("/"), !fm.fileExists(atPath: program) else { return nil }
            return Item(path: path, name: String(name.dropLast(6)))
        }
    }

    /// `claimed` holds paths other catalog entries cover; items inside them are skipped.
    /// `releasable` are claimed paths that may still go to a leftover row: they belong to catalog
    /// entries whose app is no longer installed.
    static func targets(claimed: Set<String>, releasable: Set<String>, fullDiskAccess: Bool) -> [CleanTarget] {
        let r = installed()
        var items: [Item] = []
        func scan(_ dir: String, bundleOnly: Bool = false, strip: [String] = []) {
            for name in Clutter.names(in: dir) {
                var key = name
                for s in strip where key.hasSuffix(s) { key = String(key.dropLast(s.count)) }
                if let r = key.range(of: ".binarycookies") { key = String(key[..<r.lowerBound]) }
                if key.range(of: #"^[0-9A-F]{8}-[0-9A-F]{4}-"#, options: .regularExpression) != nil { continue }
                if bundleOnly && !isBundleLike(split(key).rest) { continue }
                items.append(Item(path: dir + "/" + name, name: key))
            }
        }
        scan(lib + "/Application Support")
        scan(lib + "/Caches")
        scan(lib + "/Logs", strip: [".log"])
        scan(lib + "/HTTPStorages", bundleOnly: true)
        scan(lib + "/WebKit")
        scan(lib + "/Preferences", bundleOnly: true, strip: [".plist"])
        scan(lib + "/Application Scripts", bundleOnly: true)
        // Other apps' containers can only be read without a prompt for each with Full Disk Access.
        if fullDiskAccess {
            scan(lib + "/Containers", bundleOnly: true)
            scan(lib + "/Group Containers", bundleOnly: true)
        }
        for name in Clutter.names(in: lib) where !systemLibraryFolders.contains(name) && !name.hasPrefix(".") {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: lib + "/" + name, isDirectory: &isDir), isDir.boolValue {
                items.append(Item(path: lib + "/" + name, name: name))
            }
        }
        items += orphanedLaunchAgents()

        let held = claimed.subtracting(releasable)
        let isClaimed: (String) -> Bool = { p in
            held.contains(p) || held.contains { p.hasPrefix($0 + "/") }
        }
        let leftovers = items.filter { item in
            !isSystem(item.name) && !item.name.hasSuffix(".ShipIt") && !isClaimed(item.path)
                && (item.path.hasPrefix(lib + "/LaunchAgents/") || (!isOwned(item.name, by: r) && isQuiet(item.path)))
        }
        return group(leftovers)
    }

    // MARK: Grouping

    private static let vendorNames: [String: String] = [
        "openai": "OpenAI", "microsoft": "Microsoft", "google": "Google", "facebook": "Facebook & Messenger",
        "github": "GitHub", "jetbrains": "JetBrains", "adobe": "Adobe", "autodesk": "Autodesk",
        "exafunction": "Windsurf", "todesktop": "ToDesktop app", "now": "BlueStacks", "mathpix": "Mathpix Snip",
        "tenorshare": "Tenorshare", "starstechnologies": "PokerStars updater", "solidstatenetworks": "Solid State Networks updater",
        "musicbrainz": "MusicBrainz Picard", "kitware": "CMake", "firebase": "Firebase SDK", "segment": "Segment SDK", "tinyspeck": "Slack", "whatsapp": "WhatsApp",
        "valvesoftware": "Steam", "parallels": "Parallels", "docker": "Docker", "electron": "Electron",
    ]

    private static func group(_ items: [Item]) -> [CleanTarget] {
        struct Group {
            var title: String
            var products: [String: String] = [:]   // normalized → original
            var paths: [String] = []
        }
        var groups: [String: Group] = [:]
        var productToKey: [String: String] = [:]
        var plain: [Item] = []
        for item in items {
            let (team, rest) = split(item.name)
            guard isBundleLike(rest) else {
                if team != nil {
                    let key = "team." + team!
                    groups[key, default: Group(title: rest)].paths.append(item.path)
                    groups[key]!.products[normalize(rest)] = rest
                } else {
                    plain.append(item)
                }
                continue
            }
            let parts = rest.split(separator: ".").map(String.init)
            let vendorKey = parts.prefix(2).joined(separator: ".").lowercased()
            let vendor = parts.count >= 2 && !generic.contains(parts[1].lowercased()) ? parts[1] : parts[0]
            var g = groups[vendorKey] ?? Group(title: vendorNames[vendor.lowercased()] ?? vendor.capitalizedFirst)
            if let product = parts.dropFirst(2).first(where: { !generic.contains($0.lowercased()) && $0.first?.isLetter == true }) {
                g.products[normalize(product)] = product
                productToKey[normalize(product)] = vendorKey
            }
            productToKey[normalize(vendor)] = vendorKey
            g.paths.append(item.path)
            groups[vendorKey] = g
        }
        for item in plain {
            let n = normalize(item.name)
            let key = productToKey[n] ?? productToKey.first { n.count >= 5 && $0.key.count >= 5 && (n.hasPrefix($0.key) || $0.key.hasPrefix(n)) }?.value
                ?? "plain." + n
            var g = groups[key] ?? Group(title: item.name)
            // A plain folder name is the app's real name: "PokerStars", "GIMP".
            if key.hasPrefix("plain.") || g.products.count <= 1 { g.products = [n: item.name] }
            g.paths.append(item.path)
            groups[key] = g
        }
        return groups.map { key, g in
            var title = g.products.count == 1 && !key.hasPrefix("team.") ? g.products.values.first!.capitalizedFirst : g.title
            for suffix in ["-Stable", "-Preview", "-Beta", "-app", "-desktop", "mac"] where title.hasSuffix(suffix) && title.count > suffix.count + 2 {
                title = String(title.dropLast(suffix.count))
            }
            let where_ = Set(g.paths.map { place(of: $0) }).sorted().joined(separator: ", ")
            return CleanTarget(id: "leftover." + key, title: title,
                               detail: "Left behind by an app or tool that is no longer installed, in \(where_).",
                               symbol: "app.dashed", category: .leftovers, paths: g.paths.sorted(),
                               warning: "Its settings and data are deleted. If you still use it from somewhere MacFreeUp didn't look, it starts fresh.",
                               deleteItems: true)
        }
    }

    /// "Application Support", "Caches", ... for the detail line.
    private static func place(of path: String) -> String {
        let rel = path.dropFirst(lib.count + 1)
        let first = rel.split(separator: "/").first.map(String.init) ?? ""
        return rel.contains("/") ? first : "Library"
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
