# Changelog

All notable changes to MacFreeUp are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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
