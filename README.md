# Catchwind

Catchwind (formerly Dictation Radar) is a macOS menu bar app for dictation. You hold a key, speak,
and the text is pasted into the app you are using. Speech recognition runs on
your Mac with local models, using [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp).

The app also watches the [Open ASR Leaderboard](https://huggingface.co/spaces/hf-audio/open_asr_leaderboard).
When a model that the app can run scores clearly better than the one you use,
it tells you in the menu bar panel. Before you switch, it tests the new model on your own
Mac: it times both models, and if you have recorded a few sentences in your own
voice, it counts each model's word errors on them. Nothing switches without a
click.

## Requirements

- macOS 14 or later (`LSMinimumSystemVersion` is 14.0).
- Apple Silicon. The bundle script builds an arm64 binary.
- Swift 6 toolchain (Xcode 16 or later) to build from source.
- Disk space and a network connection for the first model download. The models
  are 0.5 GB to 2.4 GB (see Models).

## Install

There is no packaged release yet. Build from source:

```sh
git clone https://github.com/buddyh/catchwind.git
cd catchwind
./scripts/bundle.sh
open build/Catchwind.app
```

`scripts/bundle.sh` does this:

1. Runs `scripts/fetch-engine.sh`. It downloads the pinned transcribe.cpp
   v0.6.0 xcframework from the transcribe.cpp GitHub release and checks its
   SHA-256 before use. The result goes in `vendor/`.
2. Builds the release binary for arm64 with `swift build`, which also downloads
   the pinned Sparkle framework (used for app updates, see Updates).
3. Assembles `build/Catchwind.app` with the model catalog, the bundled
   radar manifest, the two test clips, the license notices and the engine and
   Sparkle frameworks.
4. Signs the frameworks and their helpers, then the app. It uses the first "Developer ID Application" identity in your
   keychain, or `SIGN_IDENTITY` if you set it, or an ad hoc signature. A stable
   identity keeps your Microphone and Accessibility grants across rebuilds. An
   ad hoc signature does not.

Releases will appear on the project's GitHub releases page once published.

On first launch the app has no model. Click the menu bar icon, open Models, and
pick one. The app downloads it, checks it, and loads it.

## Use

- Hold Right Option and speak. Release to transcribe and paste. While you
  speak, lines in a small pill at the bottom of the screen move with your voice.
- Holds shorter than 0.25 seconds are ignored as accidental taps.
- Double-tap the dictation key to keep dictating hands-free. Press it again to
  stop and paste. See Hands-free dictation.
- Press Escape while dictating to cancel.
- If you press another key while holding the dictation key, the hold is treated
  as a normal shortcut (such as an Option chord) and the recording is cancelled.
- Click the menu bar icon for your last transcript, with Copy and Fix a word.
  Right-click it for a menu with the active model, the radar status, and the timing of the last
  dictation.
- Models > Revert to <model name> goes back to the previous model.

### Hands-free dictation

In hold-to-talk mode, two quick taps leave dictation on after you let go. The
pill changes to "Hands-free" and shows the key that stops it, and the menu bar
icon becomes a filled microphone.

- To stop and paste, press the dictation key once, or choose Stop and Paste in
  the panel. To throw the recording away, press Escape or choose Cancel there.
- A tap is a press shorter than 0.25 seconds. The second tap must start less
  than 0.35 seconds after the first one ends, and must also be short. A tap and
  then a hold is a normal hold.
- Recording starts with the first press, so no words are lost between the taps.
  This also means that a single accidental tap keeps the microphone on for up to
  about 0.4 seconds more before the recording is discarded.
- Presses in the first 0.3 seconds of hands-free dictation are ignored, so a
  third tap doesn't end it.
- You can type while hands-free. A shortcut made of modifiers only, such as
  Right Option, stops dictation when you release it, so Option-E and
  Option-click still work. A shortcut with a key stops as soon as the key goes down.
- In "Press to start and stop" mode there is no double tap. One press starts and
  the next one stops.
- The microphone turns off after 15 minutes with no key held. The text goes to the
  clipboard and is never pasted. Change the limit in Settings > General. It also
  applies to "Press to start and stop" mode.

### If dictation is interrupted

The app turns the microphone off when the Mac goes to sleep, the screen locks,
you switch to another user account, the Accessibility permission is taken away,
you change or record a dictation key, or the chosen microphone is unplugged. Lost permission is noticed within about
1.5 seconds. What you said until then is transcribed and left on the clipboard,
never pasted. If macOS hides the release of a held key, for example because a
password field took over the keyboard, the app notices and ends the hold.

### Custom shortcut

In Settings > General, choose Record Shortcut and press the keys you want. You
can use:

- Two or more of Control, Option, Command and Fn with another key, such as
  Control-Option-D. Shift can be added.
- One of those modifiers with Space, such as Option-Space.
- A function key (F1 to F20), alone or with modifiers.
- Two or more of those modifiers with no other key, such as Control-Option.

Escape or Cancel ends recording without a change. Pressing a preset key, such as
Right Option, selects that preset. Change records another shortcut, and Reset
goes back to Right Option. The app remembers your shortcut while you use a preset.

The app explains why it can't use a shortcut: keys used for typing, one modifier
with a letter, Escape, Caps Lock, common shortcuts such as Control-Command-Q,
and any shortcut that is turned on in System Settings > Keyboard. It can't see
the shortcuts of other apps. Without the Accessibility permission, pressing
a macOS shortcut runs it instead of showing the reason. While the app runs, other apps don't receive the
key of your custom shortcut. Left and right modifiers count as the same, and the
shortcut stays on the same physical key when you change keyboard layouts.

## Vocabulary

Add the names and terms the model gets wrong in Vocabulary, or choose
Fix a word on a transcript in History. After each dictation, the app replaces the
misheard forms with your spelling. It matches whole words in any case, treats a
space and a hyphen as the same, and tries the longest form first.

The list is a plain text file,
`~/Library/Application Support/Catchwind/vocabulary.txt`:

```
# Names
Priya: pria, preeya
LiveTab: live tab, lifetab
Kubernetes
```

The correct spelling comes first, then a colon and what the app writes instead. A
word on its own line only gets its capitals corrected. Once a word has forms, only
those forms change. Edit the file with any program. Changes apply to the next
dictation. Lines that can't be used are skipped and listed in Settings.

Don't list an everyday word as a misheard form. `Will: will` would capitalize every
"will" you say.

Models that accept a list of expected words, such as Parakeet TDT 0.6B v3, also get
your first 100 words before they transcribe. Cohere Transcribe 2 Nano doesn't
accept one, so there only the replacement works.

### From a terminal or a coding agent

```sh
alias catchwind=/Applications/Catchwind.app/Contents/MacOS/DictationRadar
catchwind vocab add LiveTab "live tab" lifetab
catchwind vocab test "open live tab"   # open LiveTab
catchwind vocab list
```

`vocab` alone prints all commands. `skills/catchwind-vocabulary` is a skill that
teaches a coding agent to maintain the list. For Claude Code, copy the folder to
`~/.claude/skills/`. For any other agent, choose Copy Instructions on the Vocabulary
page and paste them to it.

## Settings

Click the menu bar icon and choose Settings (Command-comma while the panel is open). The
window also opens once on first launch.

**Today**, the first tab, shows what you said today, anything that needs your
attention, and the model, microphone and language in use. General, Permissions
and About are in the Settings tab.

- **General:** the dictation key (Right Option, Right Command, Right Control,
  Fn or a custom shortcut), hold to talk or press to start and stop, the microphone,
  the hands-free time limit, sounds, the language, clean or word-for-word text,
  restoring the clipboard after a paste, and Launch at Login. If the chosen microphone
  isn't connected, the app uses the system's default input and says so. To use Fn, set the Globe key option ("Press Globe key to") to "Do Nothing"
  in System Settings > Keyboard, or macOS will also react to it.
- **Vocabulary:** your own words. See Vocabulary.
- **Models:** use, download, delete or revert models, with each model's size
  and leaderboard word error rate. Below them, the leaderboard: every model's
  rank, error rate, release date, license, file size, parameters and time to transcribe
  an hour of audio on the leaderboard's GPU, and whether it runs in this app, has
  open weights, or is a cloud service. The size is the exact download for models
  this app runs, and the maker's original files for the others.
- **History:** your recent transcripts, with search, copy and delete. See
  Privacy for how they are stored.
- **Radar:** when the app last checked for new data, how old the data is, Check
  Now, the current suggestion, Your Voice (see Local A/B test), upgrade alerts
  on or off, the largest download to suggest, and suggestions you dismissed.
- **Permissions:** microphone and Accessibility status, with links to System
  Settings.

When the text is ready, the app pastes it with Command-V and then restores your
previous clipboard if nothing else wrote to it in the meantime. It does not
paste in these cases:

- The focused field is a password field, or secure input is on. Nothing is
  typed.
- You switched apps, or the focused field changed, between key down and the
  moment the text is ready. The text is left on the clipboard instead.
- No frontmost app was found. The text is left on the clipboard.

If the frontmost app has no focused field, the app still pastes.

## Updates

Release builds can update themselves with [Sparkle](https://sparkle-project.org).
Choose Check for Updates... in Settings > About or in the right-click menu, or turn on "Check for updates
automatically" in Settings > About to check once a day. Automatic checks are off
until you allow them: the app asks once, the second time it runs. When a daily
check finds an update, the item in the right-click menu changes to "Update to <version>...".

If you install an update while you dictate, the app waits until your text is
pasted before it restarts.

An app you build from source has no update controls and never checks for
updates. It lacks the public key that updates are verified with. Only
`scripts/release.sh` adds that key. See `RELEASING.md`.

## Permissions

| Permission | Why |
| --- | --- |
| Microphone | Records audio only while you dictate, or while you record a voice sample on the Radar page. The app requests it at launch. |
| Accessibility | Needed for the global key listener (the dictation key and Escape), for reading which field has focus, and for sending the Command-V paste. The app asks at launch and checks every 1.5 seconds whether it is granted. Without it the right-click menu shows "Needs Accessibility access". |
| Login Items (optional) | Only if you turn on Launch at Login in the right-click menu or in Settings. The app registers itself with macOS (`SMAppService`). macOS may ask you to approve it in System Settings. |

The app does not ask for Input Monitoring in code or in its Info.plist. It runs
as a menu bar app without a Dock icon (`LSUIElement`).

If you used a version with the bundle ID `com.buddyh.dictation-radar`, quit it before you
open a newer one. macOS sees the new bundle ID as another app, so allow Microphone and
Accessibility again, and turn Launch at Login back on if you used it. You can
remove the old entries in System Settings.

## Privacy

Audio and transcripts stay on your Mac. The app has no upload code, no
analytics, and no account. Audio is recorded to memory while you hold the key,
transcribed by the local engine, and discarded. The transcript is pasted or
placed on your clipboard.

Your vocabulary stays in `vocabulary.txt` on your Mac and is never uploaded. If a
coding agent edits it, that agent's own privacy rules apply to what it reads.

Voice samples are recorded only when you choose Record on the Radar page.
They are saved as WAV files in the `Voice/` folder (see below). The folder is
readable only by your user account (0700, files 0600). Download and Test reads
them to compare models, on this Mac. They are never uploaded. Delete
Recordings removes the folder.

Transcript history is on by default. The app saves the newest 100 transcripts
to `history.json` (see below), readable only by your user account, so you can
recover text that was pasted in the wrong place. Text refused for a password
field or secure input is never saved. Turn off Keep history on the
History page, or choose Clear History, and the file is deleted at once.

The app makes these network requests, and no others:

| Request | When | What is sent |
| --- | --- | --- |
| Model download from `huggingface.co` (the URLs in `data/runtime-catalog.json`, which may redirect to Hugging Face storage) | When you pick a model, or choose Download and Test for a suggested one | A plain GET for one pinned file. No audio, no text. |
| Radar refresh from `https://raw.githubusercontent.com/buddyh/catchwind/main/radar/v1.json` (`DRRadarURL` in Info.plist) | At launch and every 6 hours | A plain GET. It sends `If-None-Match` with the saved ETag when it has a usable cached copy. If the request fails, the app keeps the saved or bundled copy. |
| Update check from `https://github.com/buddyh/catchwind/releases/latest/download/appcast.xml` (`SUFeedURL` in Info.plist), which redirects to GitHub storage | Release builds only: when you choose Check for Updates, and once a day if you turned on automatic checks | A plain GET. The User-Agent header names the app and Sparkle versions. No system profile is sent. |
| Update download from the project's GitHub releases, which also redirects to GitHub storage | Release builds only: when you install an update, or in the background if you chose automatic downloads in the update window | The same as the update check. |

As with any HTTPS request, the servers can see your IP address.

Building from source also fetches the engine (`scripts/fetch-engine.sh`) and
Sparkle (Swift Package Manager) from GitHub. That happens in the build, not in the running app.

Files the app keeps, under `~/Library/Application Support/Catchwind/`:
downloaded models and the model selection (`Models/`), the cached radar
manifest, its ETag and the alert state (`Radar/`), your voice samples and
the sentences they read (`Voice/`, only after you record one), your vocabulary
(`vocabulary.txt` and an empty lock file, once you add a word), a link to the app
(`catchwind`, so an agent can find the `vocab` command), and the transcript history
(`history.json`, only while Keep history is on).

Versions with the bundle ID `com.buddyh.dictation-radar` kept these files in
`Dictation Radar`. The first launch of a newer version renames that folder to `Catchwind` and
copies the old settings. If both folders exist, the app uses `Catchwind` and leaves
the other alone.

## Models

The app runs only models listed in `data/runtime-catalog.json`. Each entry pins
one GGUF file by Hugging Face revision and SHA-256. A download is checked for
size and SHA-256 first. A file that does not match is not installed, so a bad
or partial download cannot become the active model.

All files are Q8_0 conversions, except the 4-bit one (Q4_K_M), made by handy-computer for transcribe.cpp.

| Model | Publisher | License | Languages in catalog | Download |
| --- | --- | --- | --- | --- |
| Cohere Transcribe 2 Nano | Cohere Labs | Apache-2.0 | 14 | 528 MB |
| Cohere Transcribe 2 | Cohere Labs | Apache-2.0 | 14 | 2.35 GB |
| Cohere Transcribe 2 (4-bit) | Cohere Labs | Apache-2.0 | 14 | 1.4 GB |
| Parakeet TDT 0.6B v3 | NVIDIA | CC-BY-4.0 | en | 740 MB |
| Parakeet Ultra | Moondream | CC-BY-4.0 | en | 740 MB |

The 14 languages are English, French, German, Italian, Spanish, Portuguese,
Greek, Dutch, Polish, Chinese, Japanese, Korean, Vietnamese and Arabic. The
catalog lists Parakeet as English only, because the radar compares English
results. For dictation, the app offers every language the loaded model has. If Cohere Transcribe 2 Nano is installed and no model is active, the
app activates it at launch. Nothing is downloaded without your action.

The converted files are modified from the originals. See
`THIRD_PARTY_NOTICES.md` for attribution, the conversion sources and license
texts.

## Radar

### Data source

`radar/v1.json` is built by `scripts/radar/import_leaderboard.py` from the public
Gradio config of the Open ASR Leaderboard Space (`hf-audio/open_asr_leaderboard`).
A GitHub Actions workflow (`.github/workflows/radar.yml`) runs the importer once
a day at 07:17 UTC, runs the importer's tests first, and commits the manifest when it
changes. The app ships a copy of the manifest and refreshes it from the repository
(see Privacy).

The importer reads the English results table and uses nine test sets: AMI,
Earnings22, Gigaspeech, SPGISpeech, URGENT24, Voice Arena Monsoon, Voxpopuli,
and the two private sets (scripted and conversational). Average WER is the
board's own average of those nine. It rejects a run, and leaves the existing
manifest untouched, when:

- the leaderboard version cannot be found,
- the table cannot be found exactly once,
- fewer than 50 rows are valid,
- more than 5 percent of rows fail validation (a missing or out-of-range score,
  or an average that differs from the nine-set mean by more than 0.02),
- or no catalog model matches exactly one leaderboard row.

If only some catalog models match, the refresh continues. A catalog model that
matches no row, or several, is logged and left without a runnable file until it
matches again.

`generatedAt` is when the content last changed. `checkedAt` is when the daily job
last checked the leaderboard successfully. To avoid a commit every day, an
unchanged manifest is rewritten, with only `checkedAt` updated, when the stored
`checkedAt` is missing or at least 7 days old. Older apps ignore the field.

Each entry keeps the name the leaderboard shows (its link text), because
several entries can share one link. The importer marks an entry `open` when
it is a Hugging Face repository or the leaderboard badges it "Open weights",
and `api` otherwise. For each repository it reads the public model API once.
`released` uses the repository creation date, which can differ from the public
launch date. The license comes from the model card or a license tag. The
parameter count comes from `safetensors.total`. Values that are not short,
printable text, valid dates or sane counts are dropped. A failed lookup logs a
warning and keeps the values already published for that model, so an outage
does not change the file. Download counts are omitted so daily fluctuations
do not trigger commits.

To build a local manifest offline, run
`python3 scripts/radar/import_leaderboard.py --config-file scripts/radar/fixtures/space-config.json --no-metadata --out /tmp/radar-offline.json`.

With `--report <path>` the importer also writes a JSON report, even when the
manifest is unchanged. It lists catalog models that did not match, and promising
models that are not in the catalog. A model is promising when it has open
weights, an allowed license (Apache-2.0, MIT or CC-BY-4.0), a known size of at
most 3 billion parameters, and is more accurate, faster or smaller by the rules
below than the most accurate catalog model of at most 1 GiB. If a catalog model of at most 1 GiB is
missing, that baseline is unknown, so no promising models are listed.

For the report, the importer also downloads `catalog.db` from the transcribe.cpp
releases: the one for the engine this app uses, and the latest if it is newer. It
lists every model the engine runs, with file sizes and times on some Macs. When
a promising model is in it, the report includes a ready-made entry for
`data/runtime-catalog.json`, with the revision and hash from Hugging Face. A
trailing `-hf` in a name is ignored here, because makers publish such copies of
their own models. When the names differ, the issue says so. A model and its copy
are proposed once, and a copy of a catalog model is not proposed. Only
models in this catalog can count as faster or smaller. If the download fails,
the report uses accuracy alone.

### Issues from the daily job

The workflow opens GitHub issues with `scripts/radar/radar_issues.py`:

- When the job fails. At most one such issue is open at a time.
- When a catalog model stops matching the leaderboard. At most one issue per
  model is open at a time.
- For each promising model in the report, once. If you close the issue, it is
  not opened again. The issue holds the ready-made entry when there is one. A
  person reviews and adds it. Nothing is added by the job.
- When a newer transcribe.cpp is released, once per version.

The script recognizes its own issues by a hidden marker line in the body, so keep
that line when you edit one. Issues are opened after the manifest is committed,
so a problem there does not stop the refresh, but it does mark the run as failed.

### Age of the data

The app can fetch the manifest without a problem while the daily job is broken,
so it also shows how old the data is. It reads `checkedAt`, the last time the
job checked the leaderboard, or `generatedAt`, when the content last changed, if
`checkedAt` is missing or not usable. A date more than one day in the future is
not used. When the data is more than 14 days old, or has no usable date,
the Radar page shows a warning and the menu shows the problem instead of "up
to date". Suggestions still work with old data.

If the saved and bundled manifests have the same `generatedAt`, the app uses the
one with the later `checkedAt`.

### Joining rows to the catalog

Each catalog entry has a `leaderboardId`, the Hugging Face repo in the row's
model link. The importer joins on it. A matched row carries the pinned file
(`runtime`). Rows with no catalog entry stay in the manifest with
`runtime: null`, so the app can tell "nothing better" from "better, but not
runnable yet". The Radar page counts the open models that are better but not
available in the app yet. Cloud services are not counted, because they can never
run on your Mac. The catalog is reviewed by hand. Hashes come from Hugging Face
LFS metadata at the pinned revision.

The app also checks that a suggested model matches its own bundled catalog
entry exactly. If not, it is not suggested until the app is updated.

### How the scorer decides an upgrade

`RadarScorer` compares the active model with every other entry in one manifest.
A model is suggested for one of three reasons, checked in this order:

- **More accurate:** average WER is at least 0.50 points lower, and at least 8
  percent lower than the active model's average, and it is better on at least 6
  of the 9 sets.
- **Faster:** average WER is at most 0.15 points higher, and on a Mac that ran
  both models it takes at most 67 percent of the time and saves at least 100 ms
  on an 11 second clip. The file is at most 1.25 times the size.
- **Smaller:** average WER is at most 0.15 points higher, the file is at most 67
  percent of the size and at least 200 MB smaller, and it takes at most 1.25
  times as long where a Mac ran both.

All of these must hold too:

- It has a score on all nine sets, and so does the active model.
- On the two guard sets (URGENT24 and Voice Arena Monsoon, the noisy and accented
  ones), it is not worse than the active model by more than 0.50 points.
- It has a runnable file in the catalog.
- That file supports your language in Settings (English at first), is within the size limit, uses an allowed license
  (Apache-2.0, MIT or CC-BY-4.0), and needs no newer engine than 0.6.0.

If several candidates pass, the app keeps the Pareto frontier: those that no
other candidate beats on average WER, size and speed on a Mac together, best WER
first. Times within 10 percent count as the same.

The Mac times are in `macSpeeds` in `data/runtime-catalog.json`. Times are
compared only when one machine ran both models. If none did, speed is left out.
`scripts/measure-models.sh` measures models on your Mac. The leaderboard's own
speed is never used here, because it comes from a datacenter GPU.

A model can have several files, such as an 8-bit and a 4-bit version. The
leaderboard scores the original model, so all its files share that score. The
engine's makers measured the 4-bit Cohere Transcribe 2 at 1.38 percent WER on
LibriSpeech test-clean, against 1.37 percent for the 8-bit file.

The size limit is 1 GB unless you change "Largest download to suggest" on
the Radar page to 2 GB, 3 GB or no limit (1 GB here is 1 GiB, 1,073,741,824
bytes). A change applies at once. A model that a higher limit lets in still
follows the 48-hour hold and the 14-day cooldown (see Alert rules). Time spent
over the limit counts toward the hold, and lowering the limit does not discard
an alert or a snooze: they return when you raise it again. With the 1 GB limit,
neither Cohere Transcribe 2 file (1.4 GB and 2.35 GB) is suggested. The limit does not hold back a
file smaller than the one you use now. When size is the only thing that
rules out a better model, the Radar page says so. You can always pick any model
under Models.

The scores are reference numbers from the leaderboard. The menu says so. They
were not measured on your Mac or your voice. The local test below is.

### Local A/B test

Leaderboard speed comes from datacenter GPUs, and leaderboard accuracy comes
from other people's speech. So before you switch, the app tests the candidate
on your Mac. Choose Download and Test in the alert or on the Radar page. The
app downloads and verifies the candidate, then runs the active model and the
candidate:

- **Speed:** on two bundled clips of about 3 and 11 seconds. Each model gets
  one warm-up run and five timed runs per clip, and the app takes the median.
  Model load time is not counted.
- **Your voice:** if you recorded sentences on the Radar page > Your
  Voice, each model transcribes every recording once. The app counts word
  errors (substitutions, deletions and insertions) against the sentence you
  read, after lowercasing and removing punctuation and accents. There are six
  sentences of about 15 words each. They include names and product words,
  because that is where models differ in real dictation.

The result is "Ready to switch" when all of these hold:

- The 3 second clip is no more than 150 ms slower than with the active model.
- The 11 second clip takes 400 ms or less, or at most 1.25 times the active
  model's time.
- If you have recordings: the candidate makes no more word errors on them than
  the active model.

The dialog shows each model's word error rate on your recordings, the timings,
and the leaderboard figures. If a check fails, it says which one. You can still
choose Switch Anyway. In both cases the default button keeps your current
model.

Six sentences are a small sample. One word can decide a close result, so the
dialog shows the counts and leaves the choice to you.

The same check is available from the command line:
`DictationRadar --ab-test <active.gguf> <candidate.gguf>`. It reads your
recordings from the `Voice/` folder, or from `DICTATION_RADAR_VOICE_DIR` if
set, and prints each transcript next to the sentence that was read.

## Alert rules

`AlertPacer` decides when an upgrade is shown in the menu. State is saved on
your Mac.

- Hold: a candidate must keep qualifying for 48 hours before it is shown. If it
  stops qualifying, the clock restarts.
- Cooldown: at most one new alert every 14 days.
- Revision: snooze and dismiss apply to one model at one pinned revision
  (`model id@revision`). A new pinned file for the same model can alert again.
  A refreshed manifest alone cannot.
- Snooze: "Remind Me in a Week" hides the alert for 7 days. When the snooze
  ends, the alert returns even inside the cooldown, and it does not restart the
  cooldown. A snooze is dropped if the candidate stops qualifying.
- Dismiss: "Don't Suggest This Model" stops alerts for that model revision.
- If the data has no scores for the model you use, nothing can be compared.
  The Radar page says so, and the alert, holds and snoozes return with the
  scores.
- An alert that is already showing stays up across relaunches while it still
  qualifies, even inside the cooldown.

The app re-checks at launch and every 6 hours. When an alert shows, the menu
bar icon changes. Setting the `DICTATION_RADAR_DEMO=1` environment variable or
the `RadarDemo` default skips the hold and cooldown so you can see an alert on
day one.

`DictationRadar --radar-check <active model id> [manifest.json]` prints what the
scorer would suggest for a given active model, with the 1 GB size limit.

## Development

```sh
./scripts/fetch-engine.sh   # once, to get vendor/TranscribeCpp.xcframework
swift build
swift test
```

Don't name the checkout folder `sparkle`. Swift Package Manager would confuse it
with the Sparkle package and stop with "product 'Sparkle' not found".

Layout:

- `Sources/DictationCore`: logic with no AppKit (state machine, hotkey tracking and
  shortcut recording, insertion and
  clipboard rules, model store, radar scorer, alert pacer, A/B timing). Unit
  tested in `Tests/DictationCoreTests`.
- `Sources/DictationRadar`: the menu bar app.
- `Sources/TranscribeCpp`: the transcribe.cpp Swift wrapper, copied from the
  transcribe.cpp repository (see `Sources/TranscribeCpp/VENDORED.md`).
- `scripts/release.sh`: builds, notarizes and publishes a release (see
  `RELEASING.md`).
- `scripts/radar`: the leaderboard importer, the issue script, and their tests
  (`python3 -m unittest discover -s scripts/radar`).
- `data/runtime-catalog.json`: the pinned model catalog.
- `radar/v1.json`: the generated radar manifest. Tests with exact figures use a
  saved copy in `Tests/DictationCoreTests/Fixtures`, so a daily update can't
  break them.

When run with `swift run` instead of from the app bundle, the app reads the
catalog, manifest and clips from the current directory, so run it from the
repository root.

## License

Catchwind is released under the MIT License. See `LICENSE`.

Third-party code and model licenses, with attribution, are in
`THIRD_PARTY_NOTICES.md`.
