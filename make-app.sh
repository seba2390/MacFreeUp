#!/bin/bash
# Builds MacFreeUp.app into ./build.
#   ./make-app.sh              for this Mac
#   ./make-app.sh --universal  for Apple Silicon and Intel (what releases ship)
#   ./make-app.sh --install    also copy it to ~/Applications
set -euo pipefail
cd "$(dirname "$0")"

UNIVERSAL=0
INSTALL=0
for arg in "$@"; do
    case "$arg" in
        --universal) UNIVERSAL=1 ;;
        --install) INSTALL=1 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

if (( UNIVERSAL )); then
    swift build -c release --arch arm64 --arch x86_64
    BIN=.build/apple/Products/Release/MacFreeUp
else
    swift build -c release
    BIN="$(swift build -c release --show-bin-path)/MacFreeUp"
fi

APP=build/MacFreeUp.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacFreeUp"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns LICENSE-MIT LICENSE-APACHE "$APP/Contents/Resources/"

# Sign with your Apple Development certificate when there is one: macOS then remembers
# privacy permissions (Full Disk Access, folder prompts) across rebuilds. Otherwise fall back
# to an ad-hoc signature, which macOS treats as a new app after every build.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')
if [[ -n "${IDENTITY:-}" ]]; then
    codesign --force --sign "$IDENTITY" "$APP" >/dev/null
    echo "Signed with $IDENTITY"
else
    codesign --force --sign - --identifier com.seba2390.MacFreeUp "$APP" >/dev/null
    echo "Signed ad-hoc (no development certificate found)"
fi

echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/MacFreeUp"), $(du -sh "$APP" | cut -f1))"

if (( INSTALL )); then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/MacFreeUp.app"
    cp -R "$APP" "$HOME/Applications/"
    echo "Installed to ~/Applications/MacFreeUp.app"
fi
