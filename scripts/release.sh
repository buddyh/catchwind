#!/usr/bin/env bash
# Build, notarize and publish a Catchwind release. See RELEASING.md.
#
# usage: scripts/release.sh <version> <build number> [stages]
#
# With no stages this is a dry run: it checks the release and prints every step
# without doing any of them. Each stage has to be asked for:
#
#   --build      build and sign with Developer ID, then verify (asks Apple for timestamps)
#   --notarize   upload the app to Apple's notary service, staple and zip it
#   --appcast    sign the zip and the update feed with the Sparkle key in your keychain
#   --publish    create the public GitHub release. Has to run alone, after the others.
#
# Environment:
#   SIGN_IDENTITY       Developer ID Application identity (default: the first in the keychain)
#   NOTARY_PROFILE      notarytool keychain profile (default: catchwind-notary)
#   SPARKLE_KEY_ACCOUNT keychain account of the Sparkle key (default: catchwind)
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="buddyh/catchwind"
KEY_FILE="Resources/sparkle-public-key.txt"
NOTARY_PROFILE="${NOTARY_PROFILE:-catchwind-notary}"
SPARKLE_KEY_ACCOUNT="${SPARKLE_KEY_ACCOUNT:-catchwind}"
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"

die() { echo "release: $*" >&2; exit 1; }
usage() { sed -n '4,20s/^# \{0,1\}//p' "$0"; }

VERSION="" BUILD="" DO_BUILD=0 DO_NOTARIZE=0 DO_APPCAST=0 DO_PUBLISH=0
for arg in "$@"; do
  case "$arg" in
    --build) DO_BUILD=1 ;;
    --notarize) DO_NOTARIZE=1 ;;
    --appcast) DO_APPCAST=1 ;;
    --publish) DO_PUBLISH=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option $arg" ;;
    *) if [ -z "$VERSION" ]; then VERSION="$arg"; elif [ -z "$BUILD" ]; then BUILD="$arg"; else die "unexpected argument $arg"; fi ;;
  esac
done
if [ -z "$BUILD" ]; then usage >&2; exit 2; fi
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version must look like 1.2.3"
[[ "$BUILD" =~ ^[1-9][0-9]{0,8}$ ]] || die "the build number must be a positive whole number"

STAGES=$((DO_BUILD + DO_NOTARIZE + DO_APPCAST))
if [ "$DO_PUBLISH" = 1 ] && [ "$STAGES" != 0 ]; then
  die "--publish has to run alone, after you have checked the finished build"
fi
DRY_RUN=0
if [ $((STAGES + DO_PUBLISH)) = 0 ]; then
  DRY_RUN=1 DO_BUILD=1 DO_NOTARIZE=1 DO_APPCAST=1 DO_PUBLISH=1
fi

TAG="v$VERSION"
NOTES="release-notes/$VERSION.md"
OUT="build/release/$VERSION-$BUILD"
APP="$OUT/Catchwind.app"
ZIP_NAME="Catchwind-$VERSION.zip"
FEED="$OUT/feed"

# Print a step, and do it unless this is a dry run.
run() {
  printf '  +'; printf ' %q' "$@"; printf '\n'
  if [ "$DRY_RUN" = 0 ]; then "$@"; fi
}

# --- Checks ---

# Without the key the app could never update itself, so this stops a dry run too.
[ -s "$KEY_FILE" ] || die "$KEY_FILE is missing. Create the Sparkle key first, see RELEASING.md."
PUBLIC_KEY="$(tr -d '[:space:]' < "$KEY_FILE")"
key_bytes="$(printf %s "$PUBLIC_KEY" | base64 -D 2>/dev/null | wc -c | tr -d ' ')" || key_bytes=0
[ "$key_bytes" = 32 ] || die "$KEY_FILE does not hold a Sparkle public key (32 bytes in base64)"

# A dry run lists every problem. A real run stops at the first one.
PROBLEMS=0
problem() {
  if [ "$DRY_RUN" = 0 ]; then die "$*"; fi
  echo "  problem: $*"
  PROBLEMS=$((PROBLEMS + 1))
}

# The build number in Info.plist at a commit, or 0.
build_at() {
  local value
  value="$(git show "$1:Resources/Info.plist" 2>/dev/null | plutil -extract CFBundleVersion raw -o - - 2>/dev/null)" || value=0
  [[ "$value" =~ ^[0-9]+$ ]] || value=0
  echo "$value"
}

check_release() {
  local plist=Resources/Info.plist highest=0 tag number
  [ -z "$(git status --porcelain)" ] || problem "the working tree has uncommitted changes"
  git merge-base --is-ancestor HEAD origin/main 2>/dev/null || problem "HEAD is not on origin/main"
  [ "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$VERSION" ] || problem "$plist does not say version $VERSION"
  [ "$(plutil -extract CFBundleVersion raw "$plist")" = "$BUILD" ] || problem "$plist does not say build $BUILD"
  [ "$(plutil -extract SUFeedURL raw "$plist")" = "https://github.com/$REPO/releases/latest/download/appcast.xml" ] \
    || problem "the update feed in $plist is not the one for $REPO"
  if plutil -extract SUPublicEDKey raw "$plist" >/dev/null 2>&1; then
    problem "SUPublicEDKey is in $plist, so source builds would update too. Keep it in $KEY_FILE."
  fi
  [ -s "$NOTES" ] || problem "$NOTES is missing. Users see it in the update window."
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then problem "the tag $TAG already exists"; fi
  # Compare with every release, not only the newest version.
  while read -r tag; do
    [ -n "$tag" ] || continue
    number="$(build_at "refs/tags/$tag")"
    if [ "$number" -gt "$highest" ]; then highest="$number"; fi
  done <<< "$(git tag --list 'v*')"
  [ "$BUILD" -gt "$highest" ] || problem "build $BUILD is not higher than $highest, the highest released build"
}

# Later stages have to use the app that was built from this commit.
check_same_commit() {
  [ -d "$APP" ] || die "$APP is missing. Run --build first."
  [ -f "$OUT/commit" ] || die "$APP did not pass its checks. Run --build again."
  [ "$(cat "$OUT/commit")" = "$(git rev-parse HEAD)" ] || die "$APP was built from another commit. Run --build again."
}

# --- Steps ---

find_identity() {
  if [ -z "${SIGN_IDENTITY:-}" ]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n1)"
  fi
  case "$SIGN_IDENTITY" in
    "Developer ID Application: "*) export SIGN_IDENTITY ;;
    *) die "no Developer ID Application identity found" ;;
  esac
}

build_app() {
  rm -rf "$OUT"
  mkdir -p "$OUT"
  rm -f vendor/.engine-version # fetch the engine again and check its SHA-256
  SPARKLE_PUBLIC_KEY="$PUBLIC_KEY" SECURE_TIMESTAMP=1 ./scripts/bundle.sh
  ditto build/Catchwind.app "$APP"
}

# Written only after verify_app, so later stages can't use an app that failed it.
# It names the commit from before the build, so nothing may have changed since.
record_commit() {
  if [ "$(git rev-parse HEAD)" != "$BUILD_COMMIT" ] || [ -n "$(git status --porcelain)" ]; then
    die "the source changed during the build. Run --build again."
  fi
  echo "$BUILD_COMMIT" > "$OUT/commit"
}

# Every program in the app needs what notarization asks for.
verify_app() {
  local file info team="" this_team count=0
  codesign --verify --strict --deep "$APP"
  [ "$(plutil -extract SUPublicEDKey raw "$APP/Contents/Info.plist")" = "$PUBLIC_KEY" ] || die "the app does not carry the public key"
  while IFS= read -r file; do
    case "$(file -b "$file")" in *Mach-O*) ;; *) continue ;; esac
    count=$((count + 1))
    info="$(codesign -d -vv "$file" 2>&1)"
    grep -q '^Authority=Developer ID Application: ' <<< "$info" || die "not signed with Developer ID: $file"
    grep -q '^CodeDirectory .*flags=[^ ]*runtime' <<< "$info" || die "no hardened runtime: $file"
    grep -q '^Timestamp=' <<< "$info" || die "no secure timestamp: $file"
    this_team="$(sed -n 's/^TeamIdentifier=//p' <<< "$info")"
    [ -z "$team" ] || [ "$team" = "$this_team" ] || die "signed by another team: $file"
    team="$this_team"
    info="$(codesign -d --entitlements - --xml "$file" 2>/dev/null)"
    if grep -q 'com.apple.security.get-task-allow' <<< "$info"; then die "debugging is allowed: $file"; fi
  done < <(find "$APP" -type f)
  [ "$count" -ge 7 ] || die "expected at least 7 programs in the app, found $count"
  echo "verified $count programs"
}

make_zip() { rm -f "$2"; ditto -c -k --sequesterRsrc --keepParent "$1" "$2"; }

# notarytool can succeed even when Apple rejects the app, so read the status.
notarize_app() {
  local result status id
  result="$(xcrun notarytool submit "$OUT/upload.zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)" \
    || die "notarytool failed: $result"
  status="$(plutil -extract status raw -o - - <<< "$result")" || die "unexpected answer from notarytool: $result"
  id="$(plutil -extract id raw -o - - <<< "$result")" || id=unknown
  if [ "$status" != Accepted ]; then
    xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    die "Apple answered \"$status\" for submission $id"
  fi
  echo "notarized: submission $id"
}

# The zip is what users get, so check the app that comes out of it.
verify_zip() {
  local dir
  dir="$(mktemp -d)"
  ditto -x -k "$OUT/unverified.zip" "$dir"
  codesign --verify --strict --deep "$dir/Catchwind.app"
  xcrun stapler validate "$dir/Catchwind.app"
  spctl --assess --type execute -vv "$dir/Catchwind.app"
  rm -rf "$dir"
}

check_key_matches() {
  [ "$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -p)" = "$PUBLIC_KEY" ] \
    || die "the Sparkle key in your keychain does not match $KEY_FILE"
}

prepare_feed() {
  rm -rf "$FEED" "$OUT/SHA256SUMS"
  mkdir -p "$FEED"
  cp "$OUT/$ZIP_NAME" "$FEED/$ZIP_NAME"
  cp "$NOTES" "$FEED/${ZIP_NAME%.zip}.md" # same name as the zip, so it becomes the release notes
}

# generate_appcast only warns when it can't sign, so check the result.
verify_appcast() {
  local feed="$FEED/appcast.xml" signature
  grep -q "<sparkle:version>$BUILD</sparkle:version>" "$feed" || die "the feed does not offer build $BUILD"
  grep -q "https://github.com/$REPO/releases/download/$TAG/$ZIP_NAME" "$feed" || die "the feed has the wrong download address"
  signature="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$feed" | head -n1)"
  [ -n "$signature" ] || die "the download is not signed in the feed"
  grep -q 'sparkle-signatures:' "$feed" || die "the feed itself is not signed"
  "$SPARKLE_BIN/sign_update" --account "$SPARKLE_KEY_ACCOUNT" --verify "$FEED/$ZIP_NAME" "$signature"
  "$SPARKLE_BIN/sign_update" --account "$SPARKLE_KEY_ACCOUNT" --verify "$feed"
}

record_checksums() { (cd "$FEED" && shasum -a 256 "$ZIP_NAME" appcast.xml > ../SHA256SUMS); }
verify_checksums() {
  [ -f "$OUT/SHA256SUMS" ] || die "the feed is missing. Run --appcast first."
  (cd "$FEED" && shasum -a 256 -c ../SHA256SUMS)
}

# --- Run ---

echo "Catchwind $VERSION (build $BUILD)"
if [ "$DRY_RUN" = 1 ]; then echo "Dry run: nothing is built, signed, uploaded or published. origin/main is as of your last fetch."; fi

echo "Checks"
run git fetch --quiet --tags origin "+refs/heads/main:refs/remotes/origin/main"
BUILD_COMMIT="$(git rev-parse HEAD)"
check_release
if [ "$DRY_RUN" = 0 ] && [ "$DO_BUILD" = 0 ]; then check_same_commit; fi

if [ "$DO_BUILD" = 1 ]; then
  echo "Build and sign (--build)"
  run find_identity
  run build_app
  run verify_app
  run record_commit
fi

if [ "$DO_NOTARIZE" = 1 ]; then
  echo "Notarize with Apple (--notarize, keychain profile $NOTARY_PROFILE)"
  # Later stages look for these, so none may be left from an earlier try.
  run rm -rf "$OUT/$ZIP_NAME" "$FEED" "$OUT/SHA256SUMS"
  run make_zip "$APP" "$OUT/upload.zip"
  run notarize_app
  run rm -f "$OUT/upload.zip"
  run xcrun stapler staple "$APP"
  run make_zip "$APP" "$OUT/unverified.zip"
  run verify_zip
  run mv "$OUT/unverified.zip" "$OUT/$ZIP_NAME" # only a verified zip gets the release name
fi

if [ "$DO_APPCAST" = 1 ]; then
  echo "Sign the update feed (--appcast, keychain account $SPARKLE_KEY_ACCOUNT)"
  if [ "$DRY_RUN" = 0 ] && [ ! -f "$OUT/$ZIP_NAME" ]; then die "$OUT/$ZIP_NAME is missing. Run --notarize first."; fi
  run check_key_matches
  run prepare_feed
  run "$SPARKLE_BIN/generate_appcast" --account "$SPARKLE_KEY_ACCOUNT" \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --link "https://github.com/$REPO" \
    --full-release-notes-url "https://github.com/$REPO/releases" \
    --embed-release-notes --maximum-deltas 0 "$FEED"
  run verify_appcast
  run record_checksums
fi

if [ "$DO_PUBLISH" = 1 ]; then
  echo "Publish on GitHub (--publish, always on its own)"
  run verify_checksums
  # gh uploads both files to a draft and then publishes it, so the feed is never missing.
  run gh release create "$TAG" "$FEED/$ZIP_NAME" "$FEED/appcast.xml" --repo "$REPO" \
    --target "$(git rev-parse HEAD)" --title "Catchwind $VERSION" --notes-file "$NOTES" --latest
fi

if [ "$PROBLEMS" != 0 ]; then
  echo "Dry run finished. A real run would stop: $PROBLEMS problem(s) above." >&2
  exit 1
fi
if [ "$DRY_RUN" = 1 ]; then echo "Dry run finished with no problems."; else echo "Done. Files are in $OUT."; fi
