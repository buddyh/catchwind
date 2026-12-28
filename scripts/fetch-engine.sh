#!/usr/bin/env bash
# Download the pinned transcribe.cpp xcframework and verify its checksum.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="0.6.0"
SHA256="f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd"
URL="https://github.com/handy-computer/transcribe.cpp/releases/download/v${VERSION}/TranscribeCpp.xcframework.zip"
mkdir -p vendor
ZIP="vendor/TranscribeCpp-${VERSION}.xcframework.zip"
if [[ -d vendor/TranscribeCpp.xcframework && -f vendor/.engine-version && "$(cat vendor/.engine-version)" == "$VERSION" ]]; then
  echo "engine ${VERSION} already present"; exit 0
fi
curl -fsSL -o "$ZIP" "$URL"
echo "${SHA256}  ${ZIP}" | shasum -a 256 -c -
rm -rf vendor/TranscribeCpp.xcframework
unzip -q -o "$ZIP" -d vendor
echo "$VERSION" > vendor/.engine-version
echo "engine ${VERSION} ready"
