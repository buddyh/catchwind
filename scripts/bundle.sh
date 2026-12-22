#!/usr/bin/env bash
# Build Catchwind.app (arm64, release) and sign it.
# SIGN_IDENTITY defaults to the first Developer ID Application identity, else ad hoc.
# A stable Developer ID signature keeps Microphone and Accessibility grants across rebuilds.
# scripts/release.sh also sets SPARKLE_PUBLIC_KEY, which turns updates on in this build,
# and SECURE_TIMESTAMP=1, which notarization needs. Local builds use neither.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/fetch-engine.sh
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
APP="build/Catchwind.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/DictationRadar" "$APP/Contents/MacOS/DictationRadar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -n "${SPARKLE_PUBLIC_KEY:-}" ]; then
  plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$APP/Contents/Info.plist"
fi
cp data/runtime-catalog.json "$APP/Contents/Resources/runtime-catalog.json"
cp radar/v1.json "$APP/Contents/Resources/radar-v1.json"
ditto Resources/clips "$APP/Contents/Resources/clips"
# The licenses ask for their notices to travel with the binaries.
mkdir -p "$APP/Contents/Resources/Licenses"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/Licenses/"
cp Sources/TranscribeCpp/THIRD-PARTY-LICENSES.md "$APP/Contents/Resources/Licenses/transcribe.cpp-THIRD-PARTY-LICENSES.md"
# The engine and Sparkle ship as dynamic frameworks: embed them and point the binary at them.
mkdir -p "$APP/Contents/Frameworks"
ditto vendor/TranscribeCpp.xcframework/macos-arm64_x86_64/CTranscribe.framework "$APP/Contents/Frameworks/CTranscribe.framework"
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/DictationRadar"
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n1)}"
IDENTITY="${IDENTITY:--}"
TIMESTAMP="--timestamp=none"
if [ "${SECURE_TIMESTAMP:-0}" = 1 ]; then TIMESTAMP="--timestamp"; fi
SIGN=(codesign --force "$TIMESTAMP" --sign "$IDENTITY")
# The hardened runtime loads only frameworks signed by the same team. An ad hoc
# signature has no team, so with it the app would crash at launch.
if [ "$IDENTITY" != "-" ]; then SIGN+=(--options runtime); fi
sign() { "${SIGN[@]}" "$@"; }
# Inside out: each item is signed before the one that contains it. Never use
# --deep, which would give every item the same options and entitlements.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign "$APP/Contents/Frameworks/CTranscribe.framework"
sign --entitlements Resources/DictationRadar.entitlements "$APP"
for item in "$SPARKLE"/Versions/B/{XPCServices/Installer.xpc,XPCServices/Downloader.xpc,Autoupdate,Updater.app} \
  "$SPARKLE" "$APP/Contents/Frameworks/CTranscribe.framework" "$APP"; do
  codesign --verify --strict "$item"
done
# Prints the vocabulary path. It fails if the app can't load its frameworks.
"$APP/Contents/MacOS/DictationRadar" vocab path >/dev/null
echo "built $APP (signed: $IDENTITY)"
if [ -d "build/Dictation Radar.app" ]; then
  echo "note: build/Dictation Radar.app is the same app under its old name. Quit it and delete it, so only one copy listens for the dictation key."
fi
