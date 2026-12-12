# MacFreeUp

A small, fast, native macOS app for finding out what's using disk space and freeing it safely.
SwiftUI, no dependencies, ~1 MB, Apple Silicon only (macOS 14+).

## Pages

- **Overview**: free space, how much can be freed, and a disk bar split by category. Below it, one
  card per category with every cache found on this Mac (tools that aren't installed are hidden):
  - **Developer tools** (~70 entries): Xcode (and archives), SwiftPM, CocoaPods, Docker (through
    the `docker` CLI), Lima/Colima, Bazel, Homebrew, npm, Yarn, pnpm, Bun, Deno, Metro, Playwright,
    Puppeteer, Selenium, Cypress, uv, pip, virtualenv/Hatch/PDM, Poetry, conda, pyenv, mise/asdf/rbenv,
    pre-commit, Cargo, rustup, sccache, ccache, vcpkg/Conan, Zig, Go, Gradle, Maven, sbt, Android
    Studio, JetBrains, VS Code, VSCodium, Zed, Sublime Text, Nova, Warp, GitHub Desktop and other Git
    apps, Postman/Insomnia/Bruno, Unity/Unreal/Godot, Julia, R, Haskell, Hex, opam, cpanm, NuGet,
    Dart, Lean, Terraform/Pulumi, Kubernetes, Vagrant, and **old extension versions** that VS Code,
    Cursor, Windsurf and the other VS Code–based editors leave behind.
  - **AI tools**: Claude app caches and Cowork VM, Claude Code, Codex, Pi, Copilot CLI and Windsurf
    old sessions, old Claude Code / Cursor CLI versions, Cline / Roo Code / Kilo Code old tasks,
    OpenCode, Goose, Amp, Factory Droid, Gemini CLI, Qwen Code, Continue, ChatGPT and Atlas,
    Perplexity and Comet, Cursor, Windsurf, Antigravity, Trae, Kiro, Copilot, and downloaded models
    (Hugging Face, PyTorch, Whisper, Keras and other ML libraries, llama.cpp, Ollama, LM Studio, Jan,
    GPT4All, Msty, AnythingLLM, DiffusionBee).
  - **Miscellaneous**: things that quietly pile up: unfinished browser downloads (often hidden) and
    other hidden files in Downloads, byte-identical duplicate downloads ("file (1).pdf"),
    installers in Downloads, screenshots older than a week, leftover "Install macOS" apps,
    iPhone/iPad firmware files and backups, caches of removed apps, saved window state, zsh
    completion dumps, broken command links and (with Full Disk Access) Mail attachment downloads.
  - **Leftovers of removed apps**: one row per app or tool that is no longer installed, gathering
    what it left across `~/Library`: Application Support, Caches, Logs, HTTPStorages, WebKit,
    Preferences, Application Scripts, launch agents whose program is gone, unknown top-level
    `~/Library` folders and (with Full Disk Access) Containers and Group Containers. An item counts
    only if no installed app or command owns it (bundle ID, vendor, signing team or name), it isn't
    part of macOS, and no file in it changed in the last three days. Every row has a warning and is
    left out of bulk cleaning.
  - **System & apps**: Trash, logs, update leftovers, Safari, Chrome, Brave, Edge, Firefox, Arc/Dia,
    Vivaldi/Opera, Spotify, Slack, Teams, Discord, Zoom, Notion/Figma/Obsidian/Linear, Steam,
    Adobe media cache and Plex caches.

  Every row has a **Clear** button; each card has **Clean All**, and the header has **Clean Safe
  Caches**. Bulk actions skip anything with a warning sign (Trash, old sessions, models, Docker
  volumes). After clearing, the item is measured again and its folders in the scan are rescanned.
  Click a row for details and paths. Sizes from the last launch show instantly while they update.
  Folders with millions of files (Bazel output bases) are measured for at most a few seconds and
  shown as "≥ size". Clearing is instant: folders are renamed into a hidden holding folder and
  deleted there in the background on 8 threads (leftovers are finished on the next launch).
- **Explorer**: folders sorted by size. Double-click to go in, ⌘↑ to go up, hover a row to move it to
  the Trash (with Undo), right-click for Finder, copy path or rescan.
- **Build Artifacts**: rebuildable folders found by the scan (node_modules, Rust/Maven `target`,
  venvs, Gradle `build`, Pods, `.next`, Swift `.build`, DerivedData, …), also below the depth limit.
- **Large Files**: every file above the size threshold, also below the depth limit.

## Fast scans

- Directories are read with `getattrlistbulk`, which returns many entries per system call, on all
  cores (or 3 threads in Gentle mode). Work is split dynamically, so one huge folder doesn't end up
  on a single thread. `~/GitHub` (660k files, 100 GB) scans in about 3 seconds.
- **Folder depth** (Settings, ⌘, or the Scan menu): folders are listed one by one only that many
  levels below the scanned folder; deeper ones are just added up, without building a tree. Turn off
  "Measure folders below the depth limit" to skip them entirely, which is the fastest option.
  Double-click a folder at the limit to list it.
- Never crosses onto other volumes, never follows symlinks, never opens cloud-storage mounts.

## No permission prompts

By default the scan skips the folders macOS asks about (Desktop, Documents, Downloads, iCloud Drive,
other apps' containers) and says how many it skipped. Grant **Full Disk Access** once to include
everything without any prompts, or choose "Ask Each Time". `make-app.sh` signs the app with your
Apple Development certificate if you have one, so macOS remembers these permissions across rebuilds.

## Safety

- Personal files only ever go to the **Trash**, with Undo.
- Permanent deletion is only offered for caches and build artifacts, and always asks first, listing
  exactly what is deleted. Items whose app must be closed first stay disabled while it runs.

## Build & install

```bash
./make-app.sh --install   # builds build/MacFreeUp.app and copies it to ~/Applications
```

Requires the Xcode command-line tools (Swift 5.10+). `MacFreeUp --benchmark <folder> [--depth N]`
and `MacFreeUp --list-targets` run a scan or measure the caches from the terminal. The icon is drawn in code by
`scripts/make-icon.swift`; run `scripts/make-icon.sh` to regenerate `Resources/AppIcon.icns`.

Headless check without UI:

```bash
.build/arm64-apple-macosx/release/MacFreeUp --benchmark ~/GitHub
```

Open straight into a scan: `open ~/Applications/MacFreeUp.app --args --scan ~/GitHub`.
