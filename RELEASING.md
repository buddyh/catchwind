# Releasing Catchwind

`scripts/release.sh` builds a signed and notarized app, and an update feed that
installed copies read. On its own it only prints what it would do. Each stage
that signs, uploads or publishes has its own flag.

## One-time setup

Do these steps yourself, on the Mac that makes the releases. They create secrets,
so no script does them for you.

### 1. Developer ID certificate

You need a "Developer ID Application" certificate in your login keychain. Check:

```sh
security find-identity -v -p codesigning
```

### 2. Sparkle signing key

Every update is signed with an EdDSA key. The app accepts only updates signed
with it. Sparkle's tools arrive with the first build:

```sh
swift build
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account catchwind
```

The private key goes in your login keychain. The tool prints the public key (44
characters that end in `=`). Put only that string in
`Resources/sparkle-public-key.txt` and commit it. It isn't a secret.

Don't put the public key in `Resources/Info.plist`. The release script adds it
to release builds. In Info.plist it would also make source builds and forks
update from this feed, and the script refuses to run.

### 3. Back up the private key

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account catchwind -x ~/catchwind-sparkle-private-key
```

Save the contents of that file in your password manager, then delete the file.
Never put it in this repository. To restore it on another Mac, use the same
command with `-f` instead of `-x`.

Take the backup seriously. Release builds check the signature of the feed and of
the download before they open it, so losing the key is hard to repair (see
below). Someone who steals it still needs your GitHub account to reach users.

### 4. Notary profile

Create an app-specific password at https://account.apple.com, then store it
under the name the script uses. The command asks for the password.

```sh
xcrun notarytool store-credentials catchwind-notary --apple-id <your Apple ID> --team-id <your team ID>
```

To use another name, set `NOTARY_PROFILE` when you run the script.

### 5. GitHub

`gh auth status` must show an account that can create releases in
`buddyh/catchwind`.

## Make a release

1. On a branch, set `CFBundleShortVersionString` (the version, such as 0.2.0) and
   `CFBundleVersion` (the build number) in `Resources/Info.plist`. The build
   number must be higher than that of every earlier release, because Sparkle
   compares build numbers, not versions.
2. Write `release-notes/0.2.0.md`. Users see it in the update window and on
   GitHub.
3. Merge to `main`, push, and check out that commit.
4. Do a dry run. It lists any problems and every step:

   ```sh
   ./scripts/release.sh 0.2.0 2
   ```

5. Build, notarize and sign the feed. You can also run these stages one by one,
   in this order:

   ```sh
   ./scripts/release.sh 0.2.0 2 --build --notarize --appcast
   ```

   macOS may ask to let the tools use your keys. The files go in
   `build/release/0.2.0-2/`.
6. Try the result. Unzip `feed/Catchwind-0.2.0.zip`, move the app to
   Applications, open it and dictate something. Read `feed/appcast.xml`.
7. Publish. This is the step users see:

   ```sh
   ./scripts/release.sh 0.2.0 2 --publish
   ```

   It creates the tag and the GitHub release, marked as latest, with the zip and
   the feed.
8. On a Mac with the previous release, choose Check for Updates and install the
   update. Also start one while dictating, to see that the app waits.

What the script checks each time: the public key exists, the working tree is
clean, HEAD is on `origin/main`, Info.plist matches the version and build number
you typed, the tag is new, and the build number is higher than in every `v*`
tag. After the build it checks that each program in the app has your Developer
ID, the hardened runtime and a secure timestamp. `--publish` uploads only files
that haven't changed since `--appcast`, built from the commit you are on.

The feed address always points at the release that GitHub marks as latest. So
every release that is marked latest must include `appcast.xml`. Mark anything
else as a pre-release.

## Recover from a bad release

Sparkle never installs an older build, so you can stop a bad update, but you
can't pull it back from Macs that have it.

1. **Stop offering it.** Mark the last good release as latest:

   ```sh
   gh release edit v0.1.9 --repo buddyh/catchwind --latest
   ```

   The feed then offers the good release again. If there is no earlier release,
   mark the bad one as a pre-release (`--prerelease`). The feed is then missing,
   and Check for Updates shows an error until the next release.
2. **Keep the bad tag.** The script reads the tags to know which build numbers
   are used. If you delete the tag, you could reuse a number, and Macs with the
   bad build would not see the fix.
3. **Fix forward.** Release the fix with a new version and a higher build number.
   To go back to old code, revert on `main` and release that as a new version.
   Everyone gets it, including people on the bad build.

Never replace the zip or the feed of a published release. The signatures would
no longer match. Make a new release.

### If notarization fails

The script prints Apple's log and stops. Nothing is public. Fix the cause, commit
if needed, and run the stages again. The version and build number are still free.

### If you lose the Sparkle key

First restore it from the backup. Without a backup, installed apps accept a new
key only from a disk image that is notarized, stapled and signed with the same
Developer ID. The feed also can't be signed with the old key, and apps ignore
such a feed until 20 days after the first failure. The script makes zips, not
disk images, so this needs manual work. Read "Rotating signing keys" in the
[Sparkle documentation](https://sparkle-project.org/documentation/) first. Change
the key or the Developer ID, never both in one release.

### If the Sparkle key is stolen

Check your GitHub account and the published releases first, because an attacker
needs both. Then change the key as described above.
