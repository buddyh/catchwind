#!/bin/zsh
set -eu
umask 077
# Copy into an isolated staging directory, without changing an installed app.
[[ $# == 2 ]] || { print -u2 'Usage: stage.sh BUILD_DIRECTORY STAGING_DIRECTORY'; exit 64; }
work="${1:A}"
dest="${2:A}/Contents"
bin="$work/.scratch/release/CatchwindMLX"
runtime="$work/.dependencies/Frameworks"
[[ -x "$bin" && ! -e "$dest" ]] || { print -u2 'Expected built helper and a fresh staging destination.'; exit 64; }
mkdir -p "$dest"/{Helpers,Frameworks,Resources}
install -m 755 "$bin" "$dest/Helpers/CatchwindMLX"
for name in Cmlx MLX MLXNN; do
    src="$runtime/$name.framework/Versions/A"
    framework="$dest/Frameworks/$name.framework"
    mkdir -p "$framework/Versions/A"
    install -m 755 "$src/$name" "$framework/Versions/A/$name"
    ditto "$src/Resources" "$framework/Versions/A/Resources"
    ln -s A "$framework/Versions/Current"
    ln -s "Versions/Current/$name" "$framework/$name"
    ln -s Versions/Current/Resources "$framework/Resources"
done
xcrun swift-stdlib-tool --copy --scan-executable "$dest/Helpers/CatchwindMLX" \
    --scan-folder "$dest/Frameworks" --platform macosx --destination "$dest/Frameworks"
install -m 644 "${0:A:h}/THIRD_PARTY_NOTICES.txt" "$dest/Resources/CatchwindMLX-Licenses.txt"
