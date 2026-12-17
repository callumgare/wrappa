#!/bin/zsh
# Builds the test host app, WineHostCheck.app, into the folder given (default: .build/app):
# the package's executable in a bundle Launch Services can open (input methods need that:
# Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Input methods"). Developer tools are needed here, never in the app.
set -euo pipefail
cd "${0:A:h}"
out=${1:-.build/app}
swift build -c debug --product wine-host-check
app=$out/WineHostCheck.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/debug/wine-host-check "$app/Contents/MacOS/wine-host-check"
cat >"$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>cafe.cals.wine-host-check</string>
  <key>CFBundleName</key><string>Wine Host Check</string>
  <key>CFBundleExecutable</key><string>wine-host-check</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "$app"
