#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
LOG="$ROOT/ios-build.log"
: > "$LOG"
exec > >(tee -a "$LOG") 2>&1

UP=ec78e3eef408111f56a6d0b1801ebb6e379ba837
echo "== licences =="
mkdir -p "$ROOT/ios/PiWeb/Licenses"
curl -fsSL "https://raw.githubusercontent.com/agegr/pi-web-android/$UP/app/src/main/assets/licenses/EasyTier-LICENSE.txt" -o "$ROOT/ios/PiWeb/Licenses/EasyTier-LICENSE.txt"
curl -fsSL "https://raw.githubusercontent.com/agegr/pi-web-android/$UP/app/src/main/assets/licenses/GPL-3.0.txt" -o "$ROOT/ios/PiWeb/Licenses/GPL-3.0.txt"

echo "== native =="
bash "$ROOT/ios/scripts/build-native-ios.sh"

echo "== icon =="
ICONSET="$ROOT/ios/PiWeb/Assets.xcassets/AppIcon.appiconset"
mkdir -p "$ICONSET"
ICON_SRC="$ROOT/app/src/main/res/drawable-nodpi/logo.png"
if ! swift "$ROOT/ios/scripts/make-icon.swift" "$ICON_SRC" "$ICONSET/AppIcon.png"; then
  echo "swift icon generator failed, falling back to sips"
  TMPI=$(mktemp -d)
  sips -z 676 676 "$ICON_SRC" --out "$TMPI/logo.png" >/dev/null
  sips --padToHeightWidth 1024 1024 --padColor FFFFFF "$TMPI/logo.png" --out "$ICONSET/AppIcon.png" >/dev/null
fi
test -s "$ICONSET/AppIcon.png"
ls -l "$ICONSET/AppIcon.png"

echo "== xcodegen =="
cd "$ROOT/ios"
xcodegen generate

echo "== xcodebuild =="
xcodebuild -project PiWeb.xcodeproj -scheme PiWeb -sdk iphoneos -configuration Release \
  -derivedDataPath "$ROOT/ios/build" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build

APP="$ROOT/ios/build/Build/Products/Release-iphoneos/PiWeb.app"
test -d "$APP"

echo "== ad-hoc sign (not an Apple signature) =="
codesign --force --sign - --timestamp=none "$APP" || true

echo "== package ipa =="
cd "$ROOT"
rm -rf Payload pi-web-ios.ipa
mkdir -p Payload
cp -R "$APP" Payload/PiWeb.app
zip -qry pi-web-ios.ipa Payload
ls -lh pi-web-ios.ipa
unzip -l pi-web-ios.ipa | head -20
