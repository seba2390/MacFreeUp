# Contributing

Bug reports, new cache locations and pull requests are welcome. Open an issue first for anything
large.

## Build and test

Needs Xcode or the Xcode command line tools (Swift 5.10+), on macOS 14 or later.

```bash
swift build && swift test         # debug build and tests
./make-app.sh --install           # build MacFreeUp.app and copy it to ~/Applications
.build/debug/MacFreeUp --list-targets --paths   # what the catalog finds on this Mac
```

## Adding a clean location

Locations live in `Sources/MacFreeUp/Catalog.swift`. Build paths from the home folder and standard
macOS locations only. A location whose contents aren't recreated automatically (history, models,
user files) needs a `warning`, which keeps it out of bulk cleaning.

## Releasing

1. Set the version in `Resources/Info.plist` (`CFBundleShortVersionString`, and bump `CFBundleVersion`).
2. Move the `Unreleased` notes in `CHANGELOG.md` under a dated `## [x.y.z]` heading.
3. Merge to `main`, then tag it: `git tag vX.Y.Z && git push origin vX.Y.Z`.

The Release workflow builds a universal app (Apple Silicon and Intel), checks it on an Intel Mac,
publishes the GitHub release and updates the Homebrew cask.
