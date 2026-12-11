# MacFreeUp

A small, fast, native macOS app for finding out what's using disk space and freeing it safely.
SwiftUI, no dependencies, ~1 MB, Apple Silicon only (macOS 14+).

## Pages

- **Overview**: free space at a glance, plus one-click **Quick clean** cards for caches that tools
  recreate on their own (Bazel, uv/pip, npm/Yarn/pnpm/Bun, Cargo, Homebrew, Go, Xcode DerivedData,
  Playwright browsers, browser caches, app-updater leftovers, logs, Trash), Claude's Cowork VM image,
  and Claude Code / Codex conversation logs older than 30 days. Each card shows its size and asks for
  confirmation, listing exactly which folders it touches. Cards whose app must be closed first
  (Claude, Xcode, browsers) stay disabled while that app runs. Read-only build trees (Bazel) are
  made writable before deletion.
- **Explorer**: folders sorted by size with proportional bars. Double-click to go in, ⌘↑ to go up,
  right-click to show in Finder, copy the path or move to the Trash.
- **Build Artifacts**: every rebuildable folder found in the scan (Rust `target/` next to a
  `Cargo.toml`, `node_modules`, Python venvs, `.next`, Swift `.build`, Xcode `DerivedData`) with
  last-activity date and an "Unused for 7/30/90+ days" filter. Deleted permanently after confirmation.
- **Large Files**: every file of 50 MB or more, sortable, movable to the Trash.

The search field filters everything the scan found (folders, and files of 50 MB or more), largest first.

## Gentle by design

- Nothing scans on launch: only the Quick clean folders are measured.
- A scan runs only when you click **Scan**, on the folder you choose (⌘R = home, ⌘O = choose).
- Scans use `fts` (what `du` uses) on 4 threads at `utility` priority, never cross onto other volumes,
  never follow symlinks and never open cloud-storage mounts, so nothing gets downloaded.
- Results stream in while scanning, and you can stop at any time.

For scale: `~/GitHub` (660k files, 100 GB) scans in about 6 seconds.

## Safety

- Personal files only ever go to the **Trash** (undo from Finder). The app reminds you to empty it.
- Permanent deletion is only offered for caches and build artifacts, and always asks first.
- Folders macOS keeps private (Desktop, Documents, Trash, some app containers) show a lock icon. Use
  **Grant Full Disk Access…** to include them. Because the app is ad-hoc signed, rebuilding it can
  make macOS forget that permission; re-grant it after an update.

## Build & install

```bash
./make-app.sh --install   # builds build/MacFreeUp.app and copies it to ~/Applications
```

Requires the Xcode command-line tools (Swift 5.10+). The icon is drawn in code by
`scripts/make-icon.swift`; run `scripts/make-icon.sh` to regenerate `Resources/AppIcon.icns`.

Headless check without UI:

```bash
.build/arm64-apple-macosx/release/MacFreeUp --benchmark ~/GitHub
```

Open straight into a scan: `open ~/Applications/MacFreeUp.app --args --scan ~/GitHub`.
