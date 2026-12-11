#!/bin/bash
# Builds MacFreeUp.app (Apple Silicon) into ./build.
#   ./make-app.sh            build only
#   ./make-app.sh --install  also copy it to ~/Applications
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64

APP=build/MacFreeUp.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/arm64-apple-macosx/release/MacFreeUp "$APP/Contents/MacOS/MacFreeUp"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" || true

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

echo "Built $APP ($(du -sh "$APP" | cut -f1))"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/MacFreeUp.app"
    cp -R "$APP" "$HOME/Applications/"
    echo "Installed to ~/Applications/MacFreeUp.app"
fi
