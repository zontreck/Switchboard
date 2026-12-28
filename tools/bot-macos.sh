#!/usr/bin/env bash
# Makes the Mac installers of the Discord bot from what tools/bot-build.sh built:
# outputs/bot/switchboardbot-macos-arm64.pkg and switchboardbot-macos-x64.pkg
#
#   tools/bot-macos.sh [platform...]
#
# They put "Switchboard Bot" into Applications. Opened like any other app, it
# runs in a Terminal window.
#
# The settings are those of tools/macos-sign.sh and tools/macos-installer.sh.
# Only the installer is notarized, which covers the app in it.
set -euo pipefail
cd "$(dirname "$0")/.."

[ $# -gt 0 ] || set -- macos-arm64 macos-x64
version="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)"
build="$(sed -n 's/^version: *[0-9.]*+\([0-9]*\).*/\1/p' pubspec.yaml)"
for platform in "$@"; do
  program="outputs/bot/$platform/switchboardbot"
  [ -f "$program" ] || { echo "ERROR: there is no $program. Run tools/bot-build.sh first." >&2; exit 1; }
  app="build/bot-$platform/Switchboard Bot.app"
  rm -rf "build/bot-$platform"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$program" "$app/Contents/MacOS/"
  chmod 755 "$app/Contents/MacOS/switchboardbot"
  cp bot/Icon/switchboardbot.icns "$app/Contents/Resources/"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>com.zontreck.switchboardbot</string>
	<key>CFBundleName</key>
	<string>Switchboard Bot</string>
	<key>CFBundleExecutable</key>
	<string>switchboardbot</string>
	<key>CFBundleIconFile</key>
	<string>switchboardbot</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$version</string>
	<key>CFBundleVersion</key>
	<string>$build</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHumanReadableCopyright</key>
	<string>Astara Studios</string>
</dict>
</plist>
PLIST
  MACOS_NOTARIZE=false tools/macos-sign.sh "$app" installers/macos/bot.entitlements
  tools/macos-installer.sh "$app" "outputs/bot/switchboardbot-$platform.pkg" "Switchboard Bot"
done
