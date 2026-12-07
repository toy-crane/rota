#!/bin/bash
# Builds a Developer ID–signed, notarized and stapled app, as a zip and a DMG for a GitHub Release,
# plus the update feed (appcast.xml) that installed copies read from the latest release.
#   scripts/release.sh
# Needs a "Developer ID Application" identity and a notarytool keychain profile, created once with:
#   xcrun notarytool store-credentials rota --team-id <TEAM_ID>
# and rota's Sparkle update signing key in the login Keychain: create it once with Sparkle's
# `generate_keys` (under .build/artifacts after a build) and back it up; its public half is the
# SPARKLE_PUBLIC_KEY default in scripts/build-app.sh. Release notes go in release-notes/<version>.md first: they are shown in the update
# window and used as the GitHub release's notes.
# Without a keychain (as in .github/workflows/release.yml), pass the credentials in the environment instead:
#   NOTARY_KEY (path to an App Store Connect API .p8), NOTARY_KEY_ID, NOTARY_ISSUER  replace the notarytool profile
#   SPARKLE_ED_PRIVATE_KEY (as exported by `generate_keys -x`)                      replaces the Keychain signing key
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="rota"
PROFILE="${NOTARY_PROFILE:-rota}"
if [ -n "${NOTARY_KEY:-}" ]; then
  NOTARY_AUTH=(--key "$NOTARY_KEY" --key-id "${NOTARY_KEY_ID:?NOTARY_KEY_ID is needed with NOTARY_KEY}" --issuer "${NOTARY_ISSUER:?NOTARY_ISSUER is needed with NOTARY_KEY}")
else
  NOTARY_AUTH=(--keychain-profile "$PROFILE")
fi
VERSION="$(awk -F'"' '/^VERSION=/ {print $2}' scripts/build-app.sh)"
NOTES="${RELEASE_NOTES:-release-notes/$VERSION.md}"
[ -s "$NOTES" ] || { echo "Write the release notes for $VERSION to $NOTES first." >&2; exit 1; }
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')}"
[ -n "$IDENTITY" ] || { echo "No Developer ID Application identity found." >&2; exit 1; }

SIGN_IDENTITY="$IDENTITY" scripts/build-app.sh
APP="build/$NAME.app"
/usr/libexec/PlistBuddy -c "Print SUPublicEDKey" "$APP/Contents/Info.plist" >/dev/null 2>&1 || { echo "The build has no SUPublicEDKey; check SPARKLE_PUBLIC_KEY in scripts/build-app.sh." >&2; exit 1; }
ZIP="build/rota-$VERSION.zip"

ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" "${NOTARY_AUTH[@]}" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose "$APP"

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

# DMG: the stapled app beside an Applications shortcut, itself signed, notarized and stapled.
DMG="build/rota-$VERSION.dmg"
STAGE="build/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" "${NOTARY_AUTH[@]}" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"
rm -rf "$STAGE"

# Update feed: one item for the zip, its release notes embedded, signed with the Sparkle key.
FEED_DIR="build/appcast"
rm -rf "$FEED_DIR" build/appcast.xml
mkdir -p "$FEED_DIR"
cp "$ZIP" "$FEED_DIR/"
cp "$NOTES" "$FEED_DIR/rota-$VERSION.md"
GENERATE_APPCAST="$(find .build/artifacts -path '*Sparkle/bin/generate_appcast' -type f | head -1)"
[ -x "$GENERATE_APPCAST" ] || { echo "Sparkle's generate_appcast was not found under .build/artifacts." >&2; exit 1; }
appcast() {
  "$GENERATE_APPCAST" "$@" --embed-release-notes \
    --download-url-prefix "https://github.com/toy-crane/rota/releases/download/v$VERSION/" \
    -o build/appcast.xml "$FEED_DIR"
}
if [ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]; then
  printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | appcast --ed-key-file -
else
  appcast
fi
grep -q "sparkle:edSignature" build/appcast.xml || { echo "appcast.xml has no EdDSA signature." >&2; exit 1; }
rm -rf "$FEED_DIR"

shasum -a 256 "$ZIP" "$DMG"
echo "Release archives: $ZIP $DMG build/appcast.xml"
echo "Publish all three in one release, so the latest release always carries the feed:"
echo "  gh release create v$VERSION \"$ZIP\" \"$DMG\" build/appcast.xml --title \"rota $VERSION\" --notes-file \"$NOTES\""
