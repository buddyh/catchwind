#!/usr/bin/env bash
# Build Catchwind.app (arm64, release) and sign it.
# SIGN_IDENTITY defaults to the first Developer ID Application identity, else ad hoc.
# A stable Developer ID signature keeps Microphone and Accessibility grants across rebuilds.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/fetch-engine.sh
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/DictationRadar"
APP="build/Catchwind.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DictationRadar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp data/runtime-catalog.json "$APP/Contents/Resources/runtime-catalog.json"
cp radar/v1.json "$APP/Contents/Resources/radar-v1.json"
ditto Resources/clips "$APP/Contents/Resources/clips"
# The engine ships as a dynamic framework: embed it and point the binary at it.
mkdir -p "$APP/Contents/Frameworks"
ditto vendor/TranscribeCpp.xcframework/macos-arm64_x86_64/CTranscribe.framework "$APP/Contents/Frameworks/CTranscribe.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/DictationRadar"
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n1)}"
IDENTITY="${IDENTITY:--}"
SIGN=(codesign --force --timestamp=none --sign "$IDENTITY")
# The hardened runtime loads only frameworks signed by the same team. An ad hoc
# signature has no team, so with it the app would crash at launch.
if [ "$IDENTITY" != "-" ]; then SIGN+=(--options runtime); fi
"${SIGN[@]}" "$APP/Contents/Frameworks/CTranscribe.framework"
"${SIGN[@]}" --entitlements Resources/DictationRadar.entitlements "$APP"
codesign --verify --strict "$APP"
# Prints the vocabulary path. It fails if the app can't load its frameworks.
"$APP/Contents/MacOS/DictationRadar" vocab path >/dev/null
echo "built $APP (signed: $IDENTITY)"
if [ -d "build/Dictation Radar.app" ]; then
  echo "note: build/Dictation Radar.app is the same app under its old name. Quit it and delete it, so only one copy listens for the dictation key."
fi
