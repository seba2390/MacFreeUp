<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" alt="MacFreeUp icon">
</p>

<h1 align="center">MacFreeUp</h1>

<p align="center">
  <a href="https://github.com/seba2390/MacFreeUp/actions/workflows/ci.yml"><img src="https://github.com/seba2390/MacFreeUp/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/seba2390/MacFreeUp/releases/latest"><img src="https://img.shields.io/github/v/release/seba2390/MacFreeUp" alt="Release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-lightgrey" alt="Universal">
  <a href="#license"><img src="https://img.shields.io/badge/license-MIT%20%2F%20Apache--2.0-green" alt="License"></a>
</p>

A small, fast, native macOS app that shows what's using your disk and frees it safely: developer
and AI tool caches, old sessions and models, download clutter, and leftovers of apps you've
deleted. It only lists what exists on your Mac, and anything that isn't recreated automatically
carries a warning and stays out of bulk cleaning.

## Install

```bash
brew install --cask seba2390/tap/macfreeup
```

Or download the zip from the [latest release](https://github.com/seba2390/MacFreeUp/releases/latest),
unzip it and move MacFreeUp to Applications. It isn't notarized yet, so macOS blocks the first
launch; allow it once with `xattr -dr com.apple.quarantine /Applications/MacFreeUp.app`.

For complete results, give MacFreeUp Full Disk Access in System Settings → Privacy & Security.

To build from source: `./make-app.sh --install` (needs Xcode or its command line tools).

## License

[MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option.
