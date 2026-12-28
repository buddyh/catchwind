#!/usr/bin/env bash
# The runtime stays inside the app. Weights are separate, user-selected downloads.
set -euo pipefail
cd "$(dirname "$0")/.."
revision=68a18492c2a59b7cb33d3ca5dc06d8be453579e4
url="https://huggingface.co/FermionResearch/Phonon-2.5-English-CoreML/resolve/$revision/bin/libphonon_coreml.dylib"
sha=9991aa7dccc6bd1011c065f01acc3411a6d436b5d439428370fe9921ed974b46
mkdir -p vendor
file=vendor/libphonon_coreml.dylib
if [[ -f "$file" ]] && echo "$sha  $file" | shasum -a 256 -c - >/dev/null; then exit 0; fi
temp="$(mktemp "$file.XXXXXX")"
trap 'rm -f "$temp"' EXIT
curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 -o "$temp" "$url"
echo "$sha  $temp" | shasum -a 256 -c -
mv "$temp" "$file"
