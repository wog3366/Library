#!/usr/bin/env bash
# Builds the Release IPA for SideStore: usage build-ipa.sh <version> <build> [output dir].
# SideStore re-signs the app on the iPhone with the user's own Apple ID, so here the app is
# only given an ad-hoc signature that carries the entitlements SideStore reads.
set -euo pipefail

VERSION="${1:?version, e.g. 1.0.0}"
BUILD="${2:?build number}"
OUT="${3:-build/ipa}"
ARCHIVE="build/Library.xcarchive"

if command -v xcbeautify >/dev/null 2>&1; then FORMATTER=(xcbeautify); else FORMATTER=(cat); fi

rm -rf "$ARCHIVE" "$OUT"
xcodebuild archive \
  -project Library.xcodeproj \
  -scheme Library \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD" | "${FORMATTER[@]}"

APP="$ARCHIVE/Products/Applications/Library.app"
APPEX="$APP/PlugIns/LibraryShare.appex"
test -d "$APP" && test -d "$APPEX"

# Inside out: the extension first, then the app that contains it.
codesign --force --sign - --timestamp=none --entitlements LibraryShare/LibraryShare.entitlements "$APPEX"
codesign --force --sign - --timestamp=none --entitlements Library/Library.entitlements "$APP"
codesign --verify --strict "$APPEX"
codesign --verify --strict "$APP"
echo "--- entitlements (extension)"; codesign -d --entitlements - "$APPEX"
echo "--- entitlements (app)"; codesign -d --entitlements - "$APP"
/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" -c "Print :CFBundleVersion" "$APP/Info.plist"

mkdir -p "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/"
(cd "$OUT" && zip -qry Library.ipa Payload)
rm -rf "$OUT/Payload"
ls -l "$OUT/Library.ipa"
shasum -a 256 "$OUT/Library.ipa"
