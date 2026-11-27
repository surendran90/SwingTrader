#!/bin/zsh
# Builds SwingTrader.app into dist/. Pass --install to copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/SwingTrader"

APP="dist/SwingTrader.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SwingTrader"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/EQUITY_L.csv "$APP/Contents/Resources/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# Ad-hoc signature: runs on this Mac without an Apple Developer account.
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/SwingTrader.app"
  cp -R "$APP" /Applications/
  echo "Installed /Applications/SwingTrader.app"
fi
