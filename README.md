# MacFreeUp

A small, fast, native macOS app for finding out what's using disk space and freeing it safely.
SwiftUI, no dependencies, ~1 MB, Apple Silicon only (macOS 14+).

## Pages

- **Overview**: free space, how much can be freed, and a disk bar split by category. Below it, one
  card per category with every cache found on this Mac (tools that aren't installed are hidden):
  - **Developer tools** (~45 known locations): Xcode, SwiftPM, CocoaPods, Docker (through the
    `docker` CLI), Bazel, Homebrew, npm, Yarn, pnpm, Bun, Deno, Playwright, Puppeteer, Cypress, uv,
    pip, Poetry, conda, pre-commit, Cargo, rustup, sccache, ccache, Go, Gradle, Maven, sbt,
    Android Studio, JetBrains, VS Code, Composer, NuGet, Dart, Hex, Lean, Terraform, Vagrant and more.
  - **AI tools**: Claude app caches and Cowork VM, Claude Code and Codex caches and old sessions,
    ChatGPT, Cursor, Windsurf, Antigravity, Copilot, Gemini CLI, Hugging Face, PyTorch, Ollama, LM Studio.
  - **System & apps**: Trash, logs, update leftovers, browser, Spotify, Slack and Teams caches.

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
