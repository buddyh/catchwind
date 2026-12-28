#!/usr/bin/env bash
# Only the arm64 C API and ONNX Runtime are shipped. Xcode reads the header at build time.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.0.4
revision=4d40f91e0ddedf4bc7937aee5a2ca5862785a745
name="sherpa-onnx-v$version-osx-arm64-shared-no-tts-lib"
archive_sha=2862e2cbd00c5a94e1a939b48f56b9d15f3a7361535e63deb92937d1928539b5
header_sha=584fab7e0a2e5efc2655fcf181f5949bf2fb506fbec0994c042cdf57b3ed277b
sherpa_library_sha=5c25bff7285fecacdbbb0a6b7be4e9eb3240b9e234adf9f00c34823992f88505
ort_sha=3567d114f7299d559993e536d605a6f46d7bc9d2542004accc80ee9bf5457f0b

verify_sherpa() {
  (cd "$1" && shasum -a 256 -c - <<CHECKSUMS
$header_sha  sherpa-onnx/c-api.h
$sherpa_library_sha  libsherpa-onnx-c-api.dylib
$ort_sha  libonnxruntime.dylib
CHECKSUMS
  )
}

mkdir -p vendor/sherpa-onnx
if verify_sherpa vendor >/dev/null 2>&1; then
  echo "sherpa-onnx $version already verified"
  exit 0
fi

tmp="$(mktemp -d vendor/.sherpa.XXXXXXXX)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/sherpa-onnx"
curl -q --proto '=https' -fsSL --retry 2 -o "$tmp/archive.tar.bz2" \
  "https://github.com/k2-fsa/sherpa-onnx/releases/download/v$version/$name.tar.bz2"
echo "$archive_sha  $tmp/archive.tar.bz2" | shasum -a 256 -c -
tar -xjf "$tmp/archive.tar.bz2" -C "$tmp" --strip-components 2 \
  "$name/lib/libsherpa-onnx-c-api.dylib" "$name/lib/libonnxruntime.dylib"
curl -q --proto '=https' -fsSL --retry 2 -o "$tmp/sherpa-onnx/c-api.h" \
  "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/$revision/sherpa-onnx/c-api/c-api.h"
verify_sherpa "$tmp"
mv "$tmp/sherpa-onnx/c-api.h" vendor/sherpa-onnx/
mv "$tmp/libsherpa-onnx-c-api.dylib" "$tmp/libonnxruntime.dylib" vendor/
echo "sherpa-onnx $version ready"
