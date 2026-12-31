#!/usr/bin/env bash
# Build a local Apple silicon app without accessing any signing identity.
set -euo pipefail
cd "$(dirname "$0")/.."
include_mlx=true
case "${1-}" in
  --without-mlx) include_mlx=false ;;
  "") ;;
  *) echo "Usage: $0 [--without-mlx]" >&2; exit 64 ;;
esac
./scripts/fetch-engine.sh
if "$include_mlx"; then
  key="$(cat Engines/CatchwindMLX/{inputs.json,prepare.py} | shasum -a 256 | cut -c1-16)"
  mlx_build="$PWD/.build/LocalMLX-$key"
  zsh Engines/CatchwindMLX/compile.sh "$mlx_build"
fi
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
APP="build/Catchwind.app"
rm -rf "$APP"
if "$include_mlx"; then
  zsh Engines/CatchwindMLX/stage.sh "$mlx_build" "$PWD/$APP"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/DictationRadar" "$APP/Contents/MacOS/DictationRadar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Catchwind.icns "$APP/Contents/Resources/Catchwind.icns"
cp data/runtime-catalog.json "$APP/Contents/Resources/runtime-catalog.json"
cp radar/v1.json "$APP/Contents/Resources/radar-v1.json"
ditto Resources/clips "$APP/Contents/Resources/clips"
# The licenses ask for their notices to travel with the binaries.
ditto Resources/Licenses "$APP/Contents/Resources/Licenses"
cp LICENSE "$APP/Contents/Resources/Licenses/"
# Make the repository links resolve inside the app, including builds without MLX.
mlx_notice="../CatchwindMLX-Licenses.txt"
if ! "$include_mlx"; then
  mlx_notice="https://github.com/buddyh/catchwind/blob/main/Engines/CatchwindMLX/THIRD_PARTY_NOTICES.txt"
fi
sed -e 's|](Resources/Licenses/|](|g' \
    -e "s|](Engines/CatchwindMLX/THIRD_PARTY_NOTICES.txt)|]($mlx_notice)|g" \
    THIRD_PARTY_NOTICES.md > "$APP/Contents/Resources/Licenses/THIRD_PARTY_NOTICES.md"
cp Sources/TranscribeCpp/THIRD-PARTY-LICENSES.md "$APP/Contents/Resources/Licenses/transcribe.cpp-THIRD-PARTY-LICENSES.md"
# The engine and Sparkle ship as dynamic frameworks: embed them and point the binary at them.
mkdir -p "$APP/Contents/Frameworks"
ditto vendor/TranscribeCpp.xcframework/macos-arm64_x86_64/CTranscribe.framework "$APP/Contents/Frameworks/CTranscribe.framework"
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
speech_libraries=(libphonon_coreml.dylib libonnxruntime.dylib libsherpa-onnx-c-api.dylib)
for lib in "${speech_libraries[@]}"; do
  install -m 755 "vendor/$lib" "$APP/Contents/Frameworks/$lib"
done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/DictationRadar"
# Remove local build paths from debug symbols before applying a local signature.
xcrun strip -S "$APP/Contents/MacOS/DictationRadar"
sign() { codesign --force --timestamp=none --sign - "$@"; }
# Sign nested helpers first so each retains its own entitlements.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign "$APP/Contents/Frameworks/CTranscribe.framework"
for lib in "${speech_libraries[@]}"; do
  sign "$APP/Contents/Frameworks/$lib"
  codesign --verify --strict "$APP/Contents/Frameworks/$lib"
done
if "$include_mlx"; then
  for item in "$APP/Contents/Frameworks/"{Cmlx,MLX,MLXNN}.framework \
    "$APP/Contents/Frameworks/"libswift*.dylib "$APP/Contents/Helpers/CatchwindMLX"; do
    [[ -e "$item" ]] || continue
    sign "$item"
    codesign --verify --strict "$item"
  done
fi
# Keep the finished app readable outside the build account even under a private umask.
chmod -R a+rX "$APP"
sign --entitlements Resources/DictationRadar.entitlements "$APP"
for item in "$SPARKLE"/Versions/B/{XPCServices/Installer.xpc,XPCServices/Downloader.xpc,Autoupdate,Updater.app} \
  "$SPARKLE" "$APP/Contents/Frameworks/CTranscribe.framework" "$APP"; do
  codesign --verify --strict "$item"
done
# Prints the vocabulary path. It fails if the app can't load its frameworks.
"$APP/Contents/MacOS/DictationRadar" vocab path >/dev/null
echo "Built $APP for this Mac."
