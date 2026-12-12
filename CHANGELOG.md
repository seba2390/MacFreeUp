# Changelog

All notable changes to MacFreeUp are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.2.0] - 2026-12-12

### Added

- **Updates inside the app.** MacFreeUp checks for a new version at launch and twice a day.
  When there is one, Update downloads it, checks it, puts it in place and restarts MacFreeUp,
  which then shows what changed. Installed with Homebrew, it updates through Homebrew. You can
  also use **MacFreeUp → Check for Updates…**, skip a version, or turn the checks off in Settings.

### Changed

- **No permission prompts at launch.** Downloads and the Desktop are only checked once you grant
  Full Disk Access (one grant, no prompts) or choose **Ask Each Time**; a card on the Overview
  offers both.
- **Updates keep MacFreeUp's permissions.** Releases are now always signed with the same
  certificate, so macOS no longer treats each new version as a new app and asks again. This
  takes effect from the next update: after installing 0.2.0, grant Full Disk Access once more.

## [0.1.0] - 2026-12-12

First public release.

- **Overview** of free space and everything that can be freed, grouped into developer tools
  (about 70 caches, from Xcode and Docker to npm, Cargo, Gradle and old editor extension
  versions), AI tools (caches, old sessions and downloaded models of coding agents and local
  model apps), miscellaneous clutter (unfinished and duplicate downloads, installers, old
  screenshots, device backups) and system and app caches. Only what exists on your Mac is shown.
- **Leftovers of removed apps**: settings, caches and data that deleted apps left across
  `~/Library`, one row per app.
- **Explorer**, **Build Artifacts** and **Large Files** pages backed by a fast parallel scanner.
- Anything that isn't recreated automatically carries a warning and is left out of bulk cleaning.
- Universal app for Apple Silicon and Intel Macs running macOS 14 or later, installable with
  Homebrew.
