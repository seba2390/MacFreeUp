import AppKit

enum CleanCategory: String, CaseIterable, Identifiable {
    case developer = "Developer tools"
    case ai = "AI tools"
    case system = "System & apps"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .developer: "hammer.fill"
        case .ai: "sparkles"
        case .system: "macwindow"
        }
    }
    var blurb: String {
        switch self {
        case .developer: "Package downloads, build caches and tool leftovers. Tools fetch or rebuild them when needed."
        case .ai: "Caches, logs, old sessions and downloaded models from AI apps and coding agents."
        case .system: "Trash, logs, browser and app caches."
        }
    }
}

/// How a target is measured and cleaned when it isn't a set of folders.
enum TargetEngine {
    case folders
    /// Docker objects, through the `docker` CLI (its disk image lives in a protected container).
    case docker(DockerScope)
}

enum DockerScope { case images, volumes }

/// A known location whose contents can be deleted safely because the owning app or tool
/// recreates them when needed (or, for `olderThanDays` targets, old history the user opts to drop).
struct CleanTarget: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let category: CleanCategory
    var paths: [String] = []
    var note: String? = nil
    /// Only files last modified more than this many days ago are deleted; folders stay.
    var olderThanDays: Int? = nil
    /// Cleaning is disabled while any of these apps (bundle IDs) is running.
    var quitFirst: [String] = []
    var quitName: String? = nil
    /// Replaces the default "recreated when needed" line in the confirmation. Targets with a
    /// warning aren't part of "Clean all".
    var warning: String? = nil
    var engine: TargetEngine = .folders
    /// Seconds to spend measuring before showing a lower bound (folders with millions of files).
    var measureBudget: TimeInterval = 30
    /// Measured with no time limit, showing the running total every few seconds, and stoppable.
    var liveMeasure = false

    // Measured state
    var size: Int64? = nil
    var blocked = false
    /// Why it couldn't be measured, e.g. "Docker isn't running".
    var unavailable: String? = nil
    /// `size` comes from the previous launch and is being re-measured.
    var stale = false
    /// Measuring stopped at `measureBudget`: `size` is a lower bound.
    var partial = false

    var existingPaths: [String] { paths.filter { FileManager.default.fileExists(atPath: $0) } }

    var isInstalled: Bool {
        switch engine {
        case .folders: !existingPaths.isEmpty
        case .docker: Tools.find("docker") != nil
        }
    }

    /// Included in "Clean all": recreated automatically, nothing personal lost.
    var isSafe: Bool { warning == nil }

    var cutoff: Date? {
        olderThanDays.map { Date().addingTimeInterval(-Double($0) * 86_400) }
    }

    /// Name of a blocking app that is running right now, if any.
    var runningBlocker: String? {
        let running = quitFirst.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        return running ? (quitName ?? "the app") : nil
    }

    var canClean: Bool { (size ?? 0) > 0 && !blocked && unavailable == nil && runningBlocker == nil }

    var confirmText: String {
        switch engine {
        case .docker(.images):
            return "Runs `docker system prune --all --force`: removes stopped containers, unused networks, images no container uses, and the build cache.\n\nImages are downloaded again when needed."
        case .docker(.volumes):
            return "Runs `docker volume prune --all --force`: removes every volume no container uses.\n\n" + (warning ?? "")
        case .folders:
            let list = existingPaths.map(Fmt.tilde).joined(separator: "\n")
            let head = olderThanDays == nil
                ? "The contents of these folders are deleted permanently:\n"
                : "Files older than \(olderThanDays!) days in these folders are deleted permanently:\n"
            return head + list + "\n\n" + (warning ?? "They're recreated when needed.")
        }
    }

    // MARK: Catalog

    static func catalog(sessionAgeDays: Int) -> [CleanTarget] {
        let h = NSHomeDirectory()
        let c = h + "/Library/Caches"
        let s = h + "/Library/Application Support"
        let fm = FileManager.default
        func children(of dir: String, where keep: (String) -> Bool) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter(keep).map { dir + "/" + $0 }
        }
        /// Chromium/Electron cache folders inside an app's support folder.
        func electron(_ base: String) -> [String] {
            ["Cache", "Code Cache", "GPUCache", "CachedData", "CachedExtensionVSIXs", "CachedProfilesData",
             "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache", "Shared Dictionary",
             "Cache.noindex", "Service Worker/CacheStorage", "logs", "Crashpad/completed"].map { base + "/" + $0 }
        }
        let updaterLeftovers = children(of: c) { $0.hasSuffix(".ShipIt") }
        let androidStudio = children(of: c + "/Google") { $0.hasPrefix("AndroidStudio") }
            + children(of: h + "/Library/Logs/Google") { $0.hasPrefix("AndroidStudio") }
        let age = sessionAgeDays
        // Bazel keeps one output base per workspace (a 32-character hash) next to shared
        // `cache` and `install` folders, in one of these places depending on version and setup.
        let user = "_bazel_" + NSUserName()
        let bazelUsers = [c + "/bazel/" + user, "/private/var/tmp/" + user, h + "/.cache/bazel/" + user]
        let bazelOutputBases = bazelUsers.flatMap { dir in
            children(of: dir) { $0.count == 32 && $0.allSatisfy(\.isHexDigit) }
        }

        return [
            // MARK: System & apps
            CleanTarget(id: "trash", title: "Trash", detail: "Files you have already moved to the Trash.",
                        symbol: "trash", category: .system, paths: [h + "/.Trash"],
                        note: "Can't be undone", warning: "Everything in the Trash is deleted permanently."),
            CleanTarget(id: "logs", title: "App logs", detail: "Diagnostic logs and crash reports written by apps.",
                        symbol: "doc.plaintext", category: .system, paths: [h + "/Library/Logs"]),
            CleanTarget(id: "updaters", title: "App update leftovers",
                        detail: "Old installers left behind by apps that update themselves.",
                        symbol: "arrow.down.app", category: .system, paths: updaterLeftovers),
            CleanTarget(id: "chrome", title: "Chrome cache", detail: "Cached web content from Google Chrome.",
                        symbol: "globe", category: .system, paths: [c + "/Google/Chrome"],
                        quitFirst: ["com.google.Chrome"], quitName: "Chrome"),
            CleanTarget(id: "brave", title: "Brave cache", detail: "Cached web content from Brave.",
                        symbol: "globe", category: .system, paths: [c + "/BraveSoftware", c + "/com.brave.Browser"],
                        quitFirst: ["com.brave.Browser"], quitName: "Brave"),
            CleanTarget(id: "edge", title: "Edge cache", detail: "Cached web content from Microsoft Edge.",
                        symbol: "globe", category: .system, paths: [c + "/Microsoft Edge", c + "/com.microsoft.edgemac"],
                        quitFirst: ["com.microsoft.edgemac"], quitName: "Edge"),
            CleanTarget(id: "firefox", title: "Firefox cache", detail: "Cached web content from Firefox.",
                        symbol: "globe", category: .system, paths: [c + "/Firefox", c + "/Mozilla"],
                        quitFirst: ["org.mozilla.firefox"], quitName: "Firefox"),
            CleanTarget(id: "arc", title: "Arc cache", detail: "Cached web content from Arc.",
                        symbol: "globe", category: .system, paths: [c + "/Arc", c + "/company.thebrowser.Browser"],
                        quitFirst: ["company.thebrowser.Browser"], quitName: "Arc"),
            CleanTarget(id: "spotify", title: "Spotify cache", detail: "Streamed music Spotify keeps for offline-like playback.",
                        symbol: "music.note", category: .system, paths: [c + "/com.spotify.client"],
                        quitFirst: ["com.spotify.client"], quitName: "Spotify"),
            CleanTarget(id: "slack", title: "Slack cache", detail: "Cached files and images from Slack.",
                        symbol: "bubble.left.and.bubble.right", category: .system,
                        paths: electron(s + "/Slack") + [c + "/com.tinyspeck.slackmacgap"],
                        quitFirst: ["com.tinyspeck.slackmacgap"], quitName: "Slack"),
            CleanTarget(id: "teams", title: "Microsoft Teams cache", detail: "Cached content from Teams.",
                        symbol: "person.3", category: .system,
                        paths: [c + "/com.microsoft.teams2", c + "/com.microsoft.teams"],
                        quitFirst: ["com.microsoft.teams2", "com.microsoft.teams"], quitName: "Teams"),

            // MARK: Developer tools
            CleanTarget(id: "xcode", title: "Xcode", detail: "DerivedData, device support files, previews and simulator caches. Xcode rebuilds them.",
                        symbol: "hammer", category: .developer,
                        paths: [h + "/Library/Developer/Xcode/DerivedData",
                                h + "/Library/Developer/Xcode/iOS DeviceSupport",
                                h + "/Library/Developer/Xcode/watchOS DeviceSupport",
                                h + "/Library/Developer/Xcode/tvOS DeviceSupport",
                                h + "/Library/Developer/Xcode/visionOS DeviceSupport",
                                h + "/Library/Developer/Xcode/UserData/Previews",
                                h + "/Library/Developer/CoreSimulator/Caches",
                                c + "/com.apple.dt.Xcode"],
                        quitFirst: ["com.apple.dt.Xcode"], quitName: "Xcode"),
            CleanTarget(id: "swiftpm", title: "Swift Package Manager", detail: "Downloaded package repositories and build manifests.",
                        symbol: "swift", category: .developer, paths: [c + "/org.swift.swiftpm"]),
            CleanTarget(id: "cocoapods", title: "CocoaPods", detail: "Downloaded pod sources.",
                        symbol: "shippingbox", category: .developer, paths: [c + "/CocoaPods"]),
            CleanTarget(id: "carthage", title: "Carthage", detail: "Downloaded dependencies and build products.",
                        symbol: "shippingbox", category: .developer, paths: [c + "/org.carthage.CarthageKit"]),
            CleanTarget(id: "docker", title: "Docker", detail: "Stopped containers, unused images and the build cache.",
                        symbol: "shippingbox.fill", category: .developer,
                        note: "Running containers are kept", engine: .docker(.images)),
            CleanTarget(id: "docker-volumes", title: "Docker unused volumes", detail: "Volumes no container uses. They can hold data, like databases.",
                        symbol: "externaldrive", category: .developer,
                        warning: "Data in these volumes is lost for good.", engine: .docker(.volumes)),
            CleanTarget(id: "bazel", title: "Bazel build outputs",
                        detail: "Output bases: build outputs, external repositories and sandboxes, one per workspace. Rebuilt on the next build.",
                        symbol: "square.stack.3d.up", category: .developer,
                        paths: bazelOutputBases, note: "Run `bazel shutdown` first",
                        measureBudget: 8, liveMeasure: true),
            CleanTarget(id: "bazel-downloads", title: "Bazel downloads",
                        detail: "Repository cache, unpacked Bazel installs and Bazel versions fetched by Bazelisk.",
                        symbol: "square.stack.3d.up", category: .developer,
                        paths: bazelUsers.flatMap { [$0 + "/cache", $0 + "/install"] }
                            + [c + "/bazelisk", h + "/.cache/bazelisk", h + "/.cache/rules_python_pycache"],
                        note: "Run `bazel shutdown` first"),
            CleanTarget(id: "brew", title: "Homebrew", detail: "Installer files Homebrew keeps after installing packages.",
                        symbol: "mug", category: .developer, paths: [c + "/Homebrew"]),
            CleanTarget(id: "npm", title: "npm", detail: "Downloaded packages, npx installs and npm logs.",
                        symbol: "shippingbox", category: .developer,
                        paths: [h + "/.npm/_cacache", h + "/.npm/_npx", h + "/.npm/_logs"]),
            CleanTarget(id: "yarn", title: "Yarn", detail: "Downloaded packages (classic and Berry).",
                        symbol: "shippingbox", category: .developer, paths: [c + "/Yarn", h + "/.yarn/berry/cache"]),
            CleanTarget(id: "pnpm", title: "pnpm", detail: "The pnpm content store and metadata cache. Projects re-link on the next install.",
                        symbol: "shippingbox", category: .developer,
                        paths: [h + "/Library/pnpm/store", c + "/pnpm", h + "/.pnpm-store"]),
            CleanTarget(id: "bun", title: "Bun", detail: "Downloaded packages.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.bun/install/cache"]),
            CleanTarget(id: "deno", title: "Deno", detail: "Downloaded modules and compiled code.",
                        symbol: "shippingbox", category: .developer, paths: [c + "/deno"]),
            CleanTarget(id: "node-tools", title: "Node.js toolchain caches", detail: "node-gyp headers, nvm downloads, Corepack and TypeScript caches.",
                        symbol: "shippingbox", category: .developer,
                        paths: [c + "/node-gyp", h + "/.node-gyp", h + "/.nvm/.cache", h + "/.cache/node/corepack",
                                c + "/typescript"]),
            CleanTarget(id: "electron", title: "Electron downloads", detail: "Electron and electron-builder binaries.",
                        symbol: "bolt", category: .developer, paths: [c + "/electron", c + "/electron-builder"]),
            CleanTarget(id: "playwright", title: "Playwright browsers", detail: "Browsers used for automated tests. `playwright install` gets them back.",
                        symbol: "theatermasks", category: .developer, paths: [c + "/ms-playwright"]),
            CleanTarget(id: "puppeteer", title: "Puppeteer browsers", detail: "Chrome builds used by Puppeteer. Downloaded again on install.",
                        symbol: "theatermasks", category: .developer, paths: [h + "/.cache/puppeteer"]),
            CleanTarget(id: "cypress", title: "Cypress", detail: "Cypress app binaries.",
                        symbol: "theatermasks", category: .developer, paths: [c + "/Cypress"]),
            CleanTarget(id: "uv", title: "uv", detail: "Python packages downloaded by uv. Re-downloaded on the next install.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.cache/uv", c + "/uv"]),
            CleanTarget(id: "pip", title: "pip", detail: "Python packages downloaded by pip.",
                        symbol: "shippingbox", category: .developer, paths: [c + "/pip", h + "/.cache/pip"]),
            CleanTarget(id: "poetry", title: "Poetry & Pipenv", detail: "Downloaded packages. Your virtualenvs are kept.",
                        symbol: "shippingbox", category: .developer,
                        paths: [c + "/pypoetry/cache", c + "/pypoetry/artifacts", c + "/pipenv"]),
            CleanTarget(id: "conda", title: "Conda packages", detail: "Package archives and extracted packages in the conda cache.",
                        symbol: "shippingbox", category: .developer,
                        paths: [h + "/miniconda3/pkgs", h + "/anaconda3/pkgs", h + "/miniforge3/pkgs",
                                h + "/opt/anaconda3/pkgs", h + "/opt/miniconda3/pkgs", h + "/.conda/pkgs"],
                        warning: "Existing environments keep working, but conda downloads packages again for new ones. `conda clean --all` is the gentler option."),
            CleanTarget(id: "pyenv", title: "pyenv downloads", detail: "Python source archives pyenv downloaded.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.pyenv/cache"]),
            CleanTarget(id: "pre-commit", title: "pre-commit", detail: "Hook environments. Recreated on the next commit.",
                        symbol: "checkmark.seal", category: .developer, paths: [h + "/.cache/pre-commit"]),
            CleanTarget(id: "cargo", title: "Cargo", detail: "Downloaded crates, their sources and git checkouts.",
                        symbol: "shippingbox", category: .developer,
                        paths: [h + "/.cargo/registry/cache", h + "/.cargo/registry/src",
                                h + "/.cargo/git/checkouts", h + "/.cargo/git/db"]),
            CleanTarget(id: "rustup", title: "rustup downloads", detail: "Toolchain downloads left after installing. Toolchains are kept.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.rustup/downloads", h + "/.rustup/tmp"]),
            CleanTarget(id: "sccache", title: "sccache", detail: "Compiler output cache.",
                        symbol: "cpu", category: .developer, paths: [c + "/Mozilla.sccache"]),
            CleanTarget(id: "ccache", title: "ccache", detail: "C/C++ compiler output cache.",
                        symbol: "cpu", category: .developer, paths: [c + "/ccache", h + "/.ccache"]),
            CleanTarget(id: "go-build", title: "Go build cache", detail: "Compiled Go packages. Rebuilt on the next build.",
                        symbol: "cube", category: .developer, paths: [c + "/go-build", c + "/golangci-lint"]),
            CleanTarget(id: "go-mod", title: "Go modules", detail: "Downloaded module sources. Fetched again on the next build.",
                        symbol: "cube", category: .developer, paths: [h + "/go/pkg/mod"]),
            CleanTarget(id: "gradle", title: "Gradle", detail: "Dependency caches, wrapper distributions and daemon logs.",
                        symbol: "shippingbox", category: .developer,
                        paths: [h + "/.gradle/caches", h + "/.gradle/wrapper/dists", h + "/.gradle/daemon"],
                        note: "Stop Gradle daemons first"),
            CleanTarget(id: "maven", title: "Maven repository", detail: "Downloaded JARs in ~/.m2.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.m2/repository"],
                        warning: "Artifacts you installed locally with `mvn install` are deleted too."),
            CleanTarget(id: "jvm-other", title: "sbt, Coursier & Kotlin", detail: "Ivy, Coursier, sbt boot and Kotlin/Native caches.",
                        symbol: "shippingbox", category: .developer,
                        paths: [c + "/Coursier", h + "/.ivy2/cache", h + "/.sbt/boot", h + "/.konan/cache"]),
            CleanTarget(id: "android", title: "Android Studio", detail: "IDE caches, logs and the Android build cache.",
                        symbol: "iphone.gen1", category: .developer,
                        paths: androidStudio + [h + "/.android/cache", h + "/.android/build-cache"],
                        quitFirst: ["com.google.android.studio"], quitName: "Android Studio"),
            CleanTarget(id: "jetbrains", title: "JetBrains IDEs", detail: "Index and cache folders. IDEs re-index on the next start.",
                        symbol: "chevron.left.forwardslash.chevron.right", category: .developer,
                        paths: [c + "/JetBrains", h + "/Library/Logs/JetBrains"], note: "Quit JetBrains IDEs first"),
            CleanTarget(id: "vscode", title: "Visual Studio Code", detail: "Caches, downloaded extension packages and logs. Settings and extensions are kept.",
                        symbol: "chevron.left.forwardslash.chevron.right", category: .developer,
                        paths: electron(s + "/Code") + [c + "/com.microsoft.VSCode", c + "/com.microsoft.VSCode.helper"],
                        quitFirst: ["com.microsoft.VSCode"], quitName: "VS Code"),
            CleanTarget(id: "composer", title: "Composer", detail: "Downloaded PHP packages.",
                        symbol: "shippingbox", category: .developer,
                        paths: [c + "/composer", h + "/.composer/cache", h + "/.cache/composer"]),
            CleanTarget(id: "ruby", title: "Bundler & RubyGems", detail: "Downloaded gem files.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.bundle/cache", h + "/.gem/specs"]),
            CleanTarget(id: "nuget", title: "NuGet", detail: ".NET packages and HTTP cache.",
                        symbol: "shippingbox", category: .developer,
                        paths: [h + "/.nuget/packages", h + "/.local/share/NuGet/v3-cache", h + "/.local/share/NuGet/http-cache"]),
            CleanTarget(id: "dart", title: "Dart & Flutter", detail: "Downloaded pub packages.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.pub-cache/hosted", h + "/.pub-cache/_temp"]),
            CleanTarget(id: "haskell", title: "Haskell (Stack, Cabal)", detail: "Downloaded package archives.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.stack/pantry", h + "/.cabal/packages"]),
            CleanTarget(id: "elixir", title: "Hex", detail: "Downloaded Elixir and Erlang packages.",
                        symbol: "shippingbox", category: .developer, paths: [h + "/.hex/packages"]),
            CleanTarget(id: "lean", title: "Lean & Mathlib", detail: "Downloaded Mathlib build cache.",
                        symbol: "function", category: .developer, paths: [h + "/.cache/mathlib"]),
            CleanTarget(id: "terraform", title: "Terraform", detail: "Provider plugin cache.",
                        symbol: "square.3.layers.3d", category: .developer, paths: [h + "/.terraform.d/plugin-cache"]),
            CleanTarget(id: "k8s", title: "Kubernetes & minikube", detail: "kubectl discovery cache and minikube downloads.",
                        symbol: "helm", category: .developer, paths: [h + "/.kube/cache", h + "/.minikube/cache"]),
            CleanTarget(id: "vagrant", title: "Vagrant boxes", detail: "Downloaded virtual machine base images.",
                        symbol: "server.rack", category: .developer, paths: [h + "/.vagrant.d/boxes"],
                        warning: "Your Vagrant VMs need these boxes; `vagrant up` downloads them again."),
            CleanTarget(id: "gh", title: "GitHub CLI", detail: "API response cache.",
                        symbol: "arrow.triangle.branch", category: .developer, paths: [h + "/.cache/gh"]),

            // MARK: AI tools
            CleanTarget(id: "claude-vm", title: "Claude Cowork VM image",
                        detail: "The Linux disk image Claude's Cowork mode runs in. Downloaded again the next time you use Cowork.",
                        symbol: "cpu", category: .ai, paths: [s + "/Claude/vm_bundles"],
                        quitFirst: ["com.anthropic.claudefordesktop"], quitName: "Claude",
                        warning: "Claude downloads the VM image again (about 1.4 GB) the next time you use Cowork. Files inside the VM's own session disk are lost."),
            CleanTarget(id: "claude-app", title: "Claude app caches", detail: "Web caches and logs of the Claude desktop app.",
                        symbol: "sparkle", category: .ai,
                        paths: electron(s + "/Claude") + [c + "/com.anthropic.claudefordesktop", h + "/Library/Logs/Claude"],
                        quitFirst: ["com.anthropic.claudefordesktop"], quitName: "Claude"),
            CleanTarget(id: "claude-code-cache", title: "Claude Code caches", detail: "Debug logs, shell snapshots, paste cache and MCP logs.",
                        symbol: "terminal", category: .ai,
                        paths: [h + "/.claude/debug", h + "/.claude/shell-snapshots", h + "/.claude/paste-cache",
                                h + "/.claude/statsig", c + "/claude-cli-nodejs"],
                        note: "Only files older than 2 days", olderThanDays: 2),
            CleanTarget(id: "claude-code-sessions", title: "Claude Code: old sessions",
                        detail: "Conversation logs and file checkpoints older than \(age) days. This is history, not a cache.",
                        symbol: "bubble.left.and.text.bubble.right", category: .ai,
                        paths: [h + "/.claude/projects", h + "/.claude/file-history", h + "/.claude/todos"],
                        note: "Old sessions can't be resumed", olderThanDays: age,
                        warning: "You won't be able to resume, rewind or search those sessions afterwards."),
            CleanTarget(id: "codex-cache", title: "Codex caches", detail: "Codex CLI caches and the Codex app's web caches.",
                        symbol: "terminal", category: .ai,
                        paths: [h + "/.codex/cache", h + "/.codex/tmp"] + electron(s + "/Codex") + [c + "/com.openai.codex"],
                        quitFirst: ["com.openai.codex"], quitName: "Codex"),
            CleanTarget(id: "codex-sessions", title: "Codex: old sessions",
                        detail: "Codex conversation logs older than \(age) days.",
                        symbol: "bubble.left.and.text.bubble.right", category: .ai,
                        paths: [h + "/.codex/sessions", h + "/.codex/archived_sessions"],
                        note: "Old sessions can't be resumed", olderThanDays: age,
                        warning: "You won't be able to resume or search those sessions afterwards."),
            CleanTarget(id: "chatgpt", title: "ChatGPT app cache", detail: "Cached content of the ChatGPT desktop app.",
                        symbol: "bubble.left", category: .ai, paths: [c + "/com.openai.chat"],
                        quitFirst: ["com.openai.chat"], quitName: "ChatGPT"),
            CleanTarget(id: "cursor", title: "Cursor", detail: "Caches, downloaded extension packages and logs. Settings are kept.",
                        symbol: "cursorarrow.rays", category: .ai,
                        paths: electron(s + "/Cursor") + [c + "/com.todesktop.230313mzl4w4u92"],
                        quitFirst: ["com.todesktop.230313mzl4w4u92"], quitName: "Cursor"),
            CleanTarget(id: "windsurf", title: "Windsurf", detail: "Caches, downloaded extension packages and logs.",
                        symbol: "wind", category: .ai,
                        paths: electron(s + "/Windsurf") + [c + "/com.exafunction.windsurf"],
                        quitFirst: ["com.exafunction.windsurf"], quitName: "Windsurf"),
            CleanTarget(id: "antigravity", title: "Antigravity", detail: "Caches, downloaded extension packages and logs.",
                        symbol: "arrow.up.circle", category: .ai,
                        paths: electron(s + "/Antigravity") + electron(s + "/Antigravity IDE")
                            + [c + "/com.google.antigravity", c + "/com.google.antigravity-ide"],
                        quitFirst: ["com.google.antigravity", "com.google.antigravity-ide"], quitName: "Antigravity"),
            CleanTarget(id: "copilot", title: "GitHub Copilot", detail: "Copilot language server caches.",
                        symbol: "airplane", category: .ai, paths: [c + "/copilot", h + "/.cache/github-copilot"]),
            CleanTarget(id: "gemini", title: "Gemini CLI", detail: "Temporary files and checkpoints.",
                        symbol: "sparkles", category: .ai, paths: [h + "/.gemini/tmp"]),
            CleanTarget(id: "opencode", title: "OpenCode", detail: "Downloaded packages and model metadata.",
                        symbol: "terminal", category: .ai, paths: [h + "/.cache/opencode"]),
            CleanTarget(id: "huggingface", title: "Hugging Face models", detail: "Models and datasets downloaded by transformers, diffusers and the hub CLI.",
                        symbol: "face.smiling", category: .ai, paths: [h + "/.cache/huggingface"],
                        warning: "Models are downloaded again the next time code uses them, which can take a long time."),
            CleanTarget(id: "torch", title: "PyTorch & Whisper models", detail: "Model weights cached by torch.hub and Whisper.",
                        symbol: "flame", category: .ai, paths: [h + "/.cache/torch", h + "/.cache/whisper"],
                        warning: "Models are downloaded again the next time code uses them."),
            CleanTarget(id: "ollama", title: "Ollama models", detail: "Local models you pulled with Ollama.",
                        symbol: "square.stack.3d.down.right", category: .ai, paths: [h + "/.ollama/models"],
                        quitFirst: ["com.electron.ollama"], quitName: "Ollama",
                        warning: "Every model is deleted; `ollama pull` downloads them again."),
            CleanTarget(id: "lmstudio", title: "LM Studio models", detail: "Local models downloaded in LM Studio.",
                        symbol: "square.stack.3d.down.right", category: .ai,
                        paths: [h + "/.lmstudio/models", h + "/.cache/lm-studio/models"],
                        quitFirst: ["ai.elementlabs.lmstudio"], quitName: "LM Studio",
                        warning: "Every downloaded model is deleted."),
        ]
    }

    // MARK: Measuring & cleaning

    struct Measurement {
        var bytes: Int64 = 0
        var blocked = false
        var unavailable: String?
        /// Stopped at the time budget; `bytes` is a lower bound.
        var partial = false
    }

    static func measure(_ target: CleanTarget) -> Measurement {
        switch target.engine {
        case .docker(let scope):
            switch Docker.reclaimable(scope) {
            case .success(let b): return Measurement(bytes: b)
            case .failure(let e): return Measurement(unavailable: e.message)
            }
        case .folders:
            var m = Measurement()
            let deadline = Date().addingTimeInterval(target.measureBudget)
            // The paths are measured side by side, sharing one time budget.
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: target.paths.count) { i in
                let p = target.paths[i]
                let budget = max(deadline.timeIntervalSinceNow, 0.5)
                let r: (bytes: Int64, readable: Bool, complete: Bool)
                if let cutoff = target.cutoff {
                    let x = BulkDir.size(p, olderThan: cutoff)
                    r = (x.bytes, x.readable, true)
                } else {
                    r = Scanner.measure(p, threads: 4, budget: budget)
                }
                lock.lock()
                m.bytes += r.bytes
                if !r.readable { m.blocked = true }
                if !r.complete { m.partial = true }
                lock.unlock()
            }
            return m
        }
    }

    /// Deletes this target's contents. Returns how many items could not be removed.
    static func clean(_ target: CleanTarget) -> Int {
        switch target.engine {
        case .docker(let scope):
            return Docker.prune(scope) ? 0 : 1
        case .folders:
            break
        }
        let fm = FileManager.default
        var failed = 0
        for p in target.paths {
            if let cutoff = target.cutoff {
                guard let e = fm.enumerator(at: URL(fileURLWithPath: p),
                                            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]) else { continue }
                var emptied: [URL] = []
                for case let url as URL in e {
                    guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]) else { continue }
                    if v.isDirectory == true { emptied.append(url); continue }
                    if v.isRegularFile != true { continue }
                    guard let m = v.contentModificationDate, m < cutoff else { continue }
                    do { try fm.removeItem(at: url) } catch { failed += 1 }
                }
                // Remove folders the cleanup left empty, deepest first.
                for url in emptied.reversed() {
                    if (try? fm.contentsOfDirectory(atPath: url.path))?.isEmpty == true {
                        try? fm.removeItem(at: url)
                    }
                }
            } else {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
                if !isDir.boolValue {
                    do { try forceRemove(p) } catch { failed += 1 }
                    continue
                }
                guard let items = try? fm.contentsOfDirectory(atPath: p) else { continue }
                for item in items {
                    do { try forceRemove(p + "/" + item) } catch { failed += 1 }
                }
            }
        }
        return failed
    }

    /// Removes a file or folder. Read-only trees (Bazel, Go) are made writable first.
    /// Instant for the caller: big trees are moved aside and deleted in the background.
    static func forceRemove(_ path: String) throws {
        try Deleter.shared.remove(path)
    }
}

// MARK: - Command-line tools

enum Tools {
    /// GUI apps get a minimal PATH, so look where package managers and Docker put things.
    static let searchPath: [String] = {
        let h = NSHomeDirectory()
        return ["/opt/homebrew/bin", "/usr/local/bin", h + "/.docker/bin", h + "/.orbstack/bin",
                "/Applications/Docker.app/Contents/Resources/bin", "/Applications/OrbStack.app/Contents/MacOS/xbin",
                h + "/.local/bin", "/usr/bin", "/bin"]
    }()

    static func find(_ name: String) -> String? {
        searchPath.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    struct Output {
        let status: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
    }

    static func run(_ exe: String, _ args: [String], timeout: TimeInterval) -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath.joined(separator: ":")
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            return Output(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let timedOut = group.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            p.terminate()
            _ = group.wait(timeout: .now() + 2)
        }
        p.waitUntilExit()
        return Output(status: p.terminationStatus,
                      stdout: String(decoding: outData, as: UTF8.self),
                      stderr: String(decoding: errData, as: UTF8.self),
                      timedOut: timedOut)
    }
}

struct ToolError: Error {
    let message: String
}

enum Docker {
    /// Bytes `prune` would free, from `docker system df`.
    static func reclaimable(_ scope: DockerScope) -> Result<Int64, ToolError> {
        guard let docker = Tools.find("docker") else { return .failure(ToolError(message: "Docker CLI not found")) }
        let r = Tools.run(docker, ["system", "df", "--format", "{{json .}}"], timeout: 10)
        guard r.status == 0, !r.timedOut else {
            return .failure(ToolError(message: "Docker isn't running"))
        }
        var total: Int64 = 0
        for line in r.stdout.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["Type"] as? String,
                  let rec = obj["Reclaimable"] as? String else { continue }
            let wanted: Bool
            switch scope {
            case .images: wanted = type == "Images" || type == "Containers" || type == "Build Cache"
            case .volumes: wanted = type == "Local Volumes"
            }
            if wanted { total += parseSize(rec) }
        }
        return .success(total)
    }

    static func prune(_ scope: DockerScope) -> Bool {
        guard let docker = Tools.find("docker") else { return false }
        let args: [String]
        switch scope {
        case .images: args = ["system", "prune", "--all", "--force"]
        case .volumes: args = ["volume", "prune", "--all", "--force"]
        }
        return Tools.run(docker, args, timeout: 1800).status == 0
    }

    /// Parses Docker's human sizes ("1.234GB", "512.3MB (40%)", "0B"); Docker uses powers of 1000.
    static func parseSize(_ s: String) -> Int64 {
        let token = s.split(separator: " ").first.map(String.init) ?? ""
        let digits = token.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(digits) else { return 0 }
        let unit = token.dropFirst(digits.count).uppercased()
        let mult: Double
        switch unit {
        case "KB": mult = 1e3
        case "MB": mult = 1e6
        case "GB": mult = 1e9
        case "TB": mult = 1e12
        default: mult = 1
        }
        return Int64(value * mult)
    }
}
