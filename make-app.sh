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

# Ad-hoc signature: enough to run locally on Apple Silicon.
codesign --force --sign - "$APP" >/dev/null

echo "Built $APP ($(du -sh "$APP" | cut -f1))"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/MacFreeUp.app"
    cp -R "$APP" "$HOME/Applications/"
    echo "Installed to ~/Applications/MacFreeUp.app"
fi
