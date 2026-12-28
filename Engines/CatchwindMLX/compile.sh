#!/bin/zsh
set -eu
umask 077
[[ $# == 1 ]] || { print -u2 'Usage: compile.sh BUILD_DIRECTORY'; exit 64; }
source_dir="${0:A:h}"
work="${1:A}"
[[ "$work" != "$source_dir" && "$work" != / ]] || exit 64
if [[ ! -e "$work/.dependencies/.input-key" && ( -e "$work/Package.swift" || -e "$work/Sources" ) ]]; then
    print -u2 'Use a dedicated helper build directory.'
    exit 64
fi
mkdir -p "$work/.tmp"
export TMPDIR="$work/.tmp" SWIFTPM_MODULECACHE_OVERRIDE="$work/.modules" CLANG_MODULE_CACHE_PATH="$work/.modules"
python3 -B "$source_dir/prepare.py" "$work"
cd "$work"
runtime="$work/.dependencies/Frameworks"
swift build -c release --arch arm64 --product CatchwindMLX -j 3 \
    --cache-path "$work/.cache" --scratch-path "$work/.scratch" \
    --config-path "$work/.config" --security-path "$work/.security" \
    --disable-keychain --disable-netrc --disable-index-store \
    -Xswiftc -F -Xswiftc "$runtime" -Xlinker -F -Xlinker "$runtime" \
    -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
    -Xlinker -dead_strip -Xlinker -S -Xlinker -x -Xswiftc -gnone -Xswiftc -Osize
