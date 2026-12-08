#!/bin/bash
# Builds "rota.app" into build/, signed with the first Apple Development identity so the Keychain
# approvals ("Claude Safe Storage", the CLI sign-in items) survive rebuilds; ad hoc when there is none.
#   scripts/build-app.sh            build only
#   scripts/build-app.sh install    also copy to /Applications and open it
# SPARKLE_PUBLIC_KEY is the public half of rota's update signing key, set below; with it empty the build has
# no update feed and never checks for updates. FEED_URL overrides the feed, e.g. a local one for testing an update.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="rota"
EXECUTABLE="RotaApp"
BUNDLE_ID="com.toycrane.rota"
VERSION="0.3.0"
APP="build/$NAME.app"
FEED_URL="${FEED_URL:-https://github.com/toy-crane/rota/releases/latest/download/appcast.xml}"
# Public half of rota's update signing key (the private half is in the release Mac's login Keychain).
SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-90goaFQoe9mpfqprZ+Pg+ZswmKpH9EwrepUyc2fSFlc=}"

# --disable-keychain: SwiftPM otherwise asks the Keychain for github.com credentials and can wait on a hidden prompt.
swift build --disable-keychain -c release --product "$EXECUTABLE"
BIN="$(swift build --disable-keychain -c release --show-bin-path)/$EXECUTABLE"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/$EXECUTABLE"
ditto "$(dirname "$BIN")/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
# The agent skill the command line install links into ~/.claude/skills/rota (docs/decisions/agent-cli.md).
ditto skills/rota "$APP/Contents/Resources/skills/rota"
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
"$BIN" --iconset "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

UPDATES=""
if [ -n "$SPARKLE_PUBLIC_KEY" ]; then
  UPDATES="  <key>SUFeedURL</key><string>$FEED_URL</string>
  <key>SUPublicEDKey</key><string>$SPARKLE_PUBLIC_KEY</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>"
else
  echo "SPARKLE_PUBLIC_KEY is not set; this build has no update feed." >&2
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>ko</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>비공식 앱입니다. Anthropic과 관계가 없고 Anthropic이 보증하지 않습니다.</string>
$UPDATES
</dict>
</plist>
PLIST

# SIGN_IDENTITY overrides the identity, e.g. a "Developer ID Application" one for release builds.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')}"
sign() {
  if [[ "$IDENTITY" == Developer\ ID* ]]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"
  elif [ -n "$IDENTITY" ]; then
    codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$@"
  else
    codesign --force --sign - "$@"
  fi
}
[ -n "$IDENTITY" ] || echo "No Apple Development identity found; signing ad hoc (macOS will ask for Keychain access after each rebuild)." >&2
# Sparkle's helpers first, inside out, as Sparkle documents for apps that sign outside Xcode.
FW="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$FW/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$FW/XPCServices/Downloader.xpc"
sign "$FW/Autoupdate"
sign "$FW/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"

if [ "${1:-}" = "install" ]; then
  pkill -x "$EXECUTABLE" 2>/dev/null || true
  rm -rf "/Applications/$NAME.app"
  cp -R "$APP" "/Applications/$NAME.app"
  open "/Applications/$NAME.app"
  echo "Installed /Applications/$NAME.app"
fi
