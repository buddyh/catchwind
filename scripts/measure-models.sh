#!/usr/bin/env bash
# Time models on this Mac with the 11 second clip that the app's own test uses.
#   scripts/measure-models.sh model.gguf [more.gguf ...]
# Copy the medians into "macSpeeds" in data/runtime-catalog.json, all from the same
# Mac. Runs the models in two rounds, so a busy moment shows up as a difference.
set -euo pipefail
[[ $# -gt 0 ]] || { echo "usage: $0 model.gguf [more.gguf ...]" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLIP="$ROOT/Resources/clips/jfk-11s.wav"
swift build -c release --package-path "$ROOT" >&2
APP="$(swift build -c release --package-path "$ROOT" --show-bin-path)/DictationRadar"
sysctl -n machdep.cpu.brand_string
for round in 1 2; do
  for model in "$@"; do
    output="$("$APP" --selftest "$model" "$CLIP" 15 2>/dev/null)" || { echo "$model: $output" >&2; exit 1; }
    result="$(/usr/bin/grep -o 'median_ms=[0-9.]*' <<<"$output")"
    echo "round $round  $(basename "$model")  $result"
  done
done
