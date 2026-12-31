# Catchwind

Catchwind is a Mac dictation app that watches the [Open ASR Leaderboard](https://huggingface.co/spaces/hf-audio/open_asr_leaderboard) for better speech models. When a compatible model qualifies, you get a menu bar alert. Open the leaderboard to see what improved and switch there. Your next dictation uses the model you picked.

Hold your hotkey, speak, then release to paste. You can also transcribe a voice memo or a video. Speech recognition runs on your Mac. No account is required.

<img src=".github/images/leaderboard.png" width="760" alt="Catchwind recommends Cohere Transcribe 2 Nano over Parakeet. The Leaderboard tab shows English word error rates, file sizes and a Use button for installed models.">

This example uses two installed models and a simulated wait for the alert. Open ASR measured the original model families on nine English test sets. Your results can differ. You can [test both models locally](#local-ab-test) before switching.

## Install

Requires an Apple silicon Mac running macOS 14 or later. You’ll need an internet connection to download a model. The download size depends on which model you choose.

[Download Catchwind for Mac](https://github.com/buddyh/catchwind/releases/latest) · Choose the Catchwind ZIP under **Assets**.

Version 0.3.0 adds three more local engines and a signed catalog of [model downloads](#models). If you use 0.2.1, choose **Catchwind → Check for App Updates…**.

Quit any other copy of Catchwind. Open the ZIP, move **Catchwind** to **Applications** and open it there before granting permissions. You can also [build from source](#build-from-source).

The app includes a snapshot of the leaderboard. Live scores require the [data file](radar/v1.json) to be accessible at the configured address. If it is unavailable, the Leaderboard tab shows the last available results. You can still download compatible models and switch between them.

Open **Leaderboard** to compare models that work on your Mac. Check the word error rate and download size, then click **Download and Use** next to the model you want. Wait for **In use**. You can also [import a compatible speech model](#try-a-local-gguf). Downloaded models work offline.

For files, you can go straight to **Today** and drop in a recording.
For live dictation, open **Settings → Permissions** and grant Microphone
and Accessibility to the copy of Catchwind you plan to keep.
In **Settings → General**, check **Dictation key**. Pick a preset or choose
**Record Shortcut** to [set your own shortcut](#custom-shortcut).

Click where you want the text to go. Hold your hotkey and speak. Release to paste. If the text doesn’t appear, check **Settings → Permissions**.
With history on, you can also right-click the menu bar icon and choose
**Copy Last Transcript**.

## Use

- In **Hold to talk** mode, hold your hotkey while you speak.
  Release it to transcribe and paste. The lines at the bottom of the screen
  move with your voice.
- Holds shorter than 0.25 seconds are ignored as accidental taps.
- In the same mode, double-tap your hotkey for [hands-free dictation](#hands-free-dictation).
  Press it again to stop and paste.
- If you prefer separate presses, choose **Press to start and stop** in
  **Settings → General**.
- Press Escape while dictating to cancel.
- If you press another key while holding the dictation key, the hold is treated
  as a normal shortcut (such as an Option chord) and the recording is cancelled.
- Click the menu bar icon for your last transcript, with Copy and Fix a word.
  Right-click it for a menu with the active model, the leaderboard sync status, and the timing of the last
  dictation.
- Choose **Switch Back** in Leaderboard or Models to return to your previous model.

### Transcribe an audio or video file

Drop a file onto **Today** or choose **File → Transcribe File…** (⌘O). The app uses the active model, language, style and
vocabulary. A file needs neither microphone nor Accessibility access.

- Use a local, self-contained recording. M4A, MP3, WAV, AAC, AIFF, CAF,
  FLAC, MP4, MOV and M4V work with codecs macOS can read. For a video,
  Catchwind uses the first audio track.
- Long files are read in short sections, splitting near quiet points.
  **Time marks** adds each section's approximate start. You can keep
  dictating while the file runs or choose **Stop** to keep completed sections.
- Click the text to correct it. Choose **Copy** or **Save Text…** before
  closing. Catchwind never pastes a file transcript automatically or adds
  it to dictation history. It leaves your original file alone.

### Choose where dictation goes

**Settings → General → After dictation** defaults to **Paste into app**.
Choose **Copy only** to leave the words on your clipboard without sending
Command-V. To reuse the latest saved dictation, focus the destination and
right-click the menu bar icon for **Paste Last Transcript**. Recovery from
the menu requires Keep history. It still checks for a changed target or
password field.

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

In **Settings → General**, choose **Record Shortcut** under **Dictation key**
and press the keys you want. Catchwind accepts these combinations.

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
QuickTime: quick time, quicktyme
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

Run this from the repository root. If you moved the app to Applications, replace `$PWD/build` with `/Applications` on the first line.

```sh
CW="$PWD/build/Catchwind.app/Contents/MacOS/DictationRadar"
"$CW" vocab add QuickTime "quick time" quicktyme
"$CW" vocab test "open quick time"   # open QuickTime
"$CW" vocab list
```

`vocab` alone prints all commands. `skills/catchwind-vocabulary` is a skill that
teaches a coding agent to maintain the list. For Claude Code, copy the folder to
`~/.claude/skills/`. For any other agent, choose Copy Instructions on the Vocabulary
page and paste them to it.

## Settings

Open Catchwind from the menu bar or Finder. With the window open you can switch back to it with Command-Tab, use the File and Edit menus, and open Settings with ⌘,. Close the window with ⌘W to keep dictating from the menu bar. Use ⌘Q to quit.

Press ⌘1 through ⌘5 to open Today, Leaderboard, Models, History or Vocabulary. Press ⌘R to refresh the leaderboard.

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
- **Leaderboard:** compare the models this build supports for your language, ranked by English word error rate. Choose **Use** for an installed model or **Download and Use** for a new one. The complete Open ASR results, including cloud services, open in your browser.
- **Models:** install, import, test or remove models. You can also switch back to your last model.
- **History:** search, copy or delete recent transcripts. See Privacy for storage details.
- **Permissions:** microphone and Accessibility status, with links to System
  Settings.

With the default settings, the app pastes text with Command-V and then restores your
previous clipboard if nothing else wrote to it in the meantime. It does not
paste in these cases:

- The focused field is a password field, or secure input is on. Nothing is
  typed.
- You switched apps, or the focused field changed, between key down and the
  moment the text is ready. The text is left on the clipboard instead.
- No frontmost app was found. The text is left on the clipboard.

If the frontmost app has no focused field, the app still pastes.

## Updates

In the downloaded app, choose **Catchwind → Check for App Updates…**. You can turn automatic checks on or off in **Settings → About**. Updates require access to the release files without signing in. If they are unavailable, download the latest ZIP you have access to and replace the app in Applications after quitting it.

For a source build, rebuild from the latest source to update. Leaderboard refreshes and model downloads run independently.

## Permissions

| Permission | Why |
| --- | --- |
| Microphone | Records audio only while you dictate or record a voice sample on the Leaderboard tab. Use **Allow** in Settings → Permissions. |
| Accessibility | Needed for the dictation key and Escape, for reading which field has focus, and for sending the Command-V paste. Choose **Open Settings** in Permissions and enable Catchwind. The app checks for access every 1.5 seconds. |
| Notifications (optional) | Turn on **Also send macOS notifications** under Leaderboard for a banner with the suggested model. Your dictation is never included. |
| Login Items (optional) | Only if you turn on Launch at Login in the right-click menu or in Settings. The app registers itself with macOS (`SMAppService`). macOS may ask you to approve it in System Settings. |

The app does not ask for Input Monitoring in code or in its Info.plist. It shows a Dock icon only while its main window is open.

If you used an early development build, quit that copy before you open the new one. macOS sees the new bundle ID as another app, so allow Microphone and
Accessibility again, and turn Launch at Login back on if you used it. You can
remove the old entries in System Settings.

## Privacy

Audio and transcripts stay on your Mac. The app has no upload code, no
analytics, and no account. Audio is recorded to memory while you hold the key,
transcribed by the local engine, and discarded. The transcript is pasted or
placed on your clipboard.

Your vocabulary stays in `vocabulary.txt` on your Mac and is never uploaded. If a
coding agent edits it, that agent's own privacy rules apply to what it reads.

Voice samples are recorded only when you choose Record on the Leaderboard tab.
They are saved as WAV files in the `Voice/` folder (see below). The folder is
readable only by your user account (0700, files 0600). Compare and Download
and Test read them on this Mac. They are never uploaded. Delete
Recordings removes the folder.

Transcript history is on by default. The app saves the newest 100 transcripts
to `history.json` (see below), readable only by your user account, so you can
recover text that was pasted in the wrong place. Text refused for a password
field or secure input is never saved. Turn off Keep history on the
History page, or choose Clear History, and the file is deleted at once.

The app makes these network requests, and no others:

| Request | When | What is sent |
| --- | --- | --- |
| App updates from GitHub in the downloaded app | When you check for updates or allow automatic checks | Sparkle requests the signed update feed and, for an update, the ZIP. These requests contain no recordings or transcripts. |
| Model download from `huggingface.co` (URLs in the bundled or signed catalog, which may redirect to Hugging Face storage) | When you pick a model, or choose Download and Test for a suggested one | One GET per pinned file. No recordings or transcripts are sent. |
| Signed download list at `radar/catalog-v1.json` beside the scores, in builds with catalog updates | With each radar check, even when scores are unchanged | One GET for model descriptions and file checksums. No model selections or audio are sent. |
| Radar refresh from `https://raw.githubusercontent.com/buddyh/catchwind/main/radar/v1.json` (`DRRadarURL` in Info.plist) | At launch, every 6 hours, on wake if overdue, 15 minutes after a failed check and when you choose Check Now | A plain GET. It sends `If-None-Match` with the saved ETag when it has a usable cached copy. If the request fails, the app keeps the saved or bundled copy. |

As with any HTTPS request, the servers can see your IP address.

Building from source also fetches speech libraries and Swift dependencies from GitHub and Hugging Face. The installed app only downloads model data when you choose a model.

Files the app keeps, under `~/Library/Application Support/Catchwind/`:
downloaded and imported models and the model selection (`Models/`), the cached radar
manifest, its ETag, signed download list and alert state (`Radar/`), your voice samples and
the sentences they read (`Voice/`, only after you record one), your vocabulary
(`vocabulary.txt` and an empty lock file, once you add a word), a link to the app
(`catchwind`, so an agent can find the `vocab` command), and the transcript history
(`history.json`, only while Keep history is on).

If you used an early development build, Catchwind migrates the previous data folder and
copies the old settings. If both folders exist, the app uses `Catchwind` and leaves
the other alone.

## Models

Open **Leaderboard** to see ranked models for your Mac and language. Choose **Download and Use** or **Use**. Catchwind picks the engine, checks every file and prepares the new model before switching. Keep using the same shortcut. File transcription uses your selected model too.

**Models** also lets you download without switching, compare two installed models and switch back. If you start a dictation while a new package loads, Catchwind keeps the current model. Choose **Use** when you finish.

Catchwind 0.3.0 includes four local engines and the 11 download choices below. A [signed catalog](#new-downloads-between-app-versions) adds more choices as they become available. Catchwind downloads only the models you choose.

| Speech model | Local engine | Languages in catalog | Download |
| --- | --- | --- | ---: |
| Cohere Transcribe 2 Nano (default) | transcribe.cpp | 14 | 528 MB |
| Cohere Transcribe 2 | transcribe.cpp | 14 | 2.35 GB |
| Cohere Transcribe 2 (4-bit) | transcribe.cpp | 14 | 1.40 GB |
| Parakeet TDT 0.6B v3 | transcribe.cpp | English | 740 MB |
| Parakeet Ultra | transcribe.cpp | English | 740 MB |
| Phonon 2.5 English | Fermion Core ML | English | 345 MB |
| Phonon 2.5 Multilingual | Fermion Core ML | 25, detected from speech | 346 MB |
| SpeedASR v1 65M | sherpa-onnx | English | 266 MB |
| Rumble 2 Flash (8-bit) | sherpa-onnx | 30 | 651 MB |
| Qwen3 ASR 0.6B (4-bit) | MLX | 29 | 713 MB |
| AISpeech ASR 1206 | MLX | English | 4.09 GB |

Phonon requires macOS 15 or later. Its first setup can take a minute or two while macOS prepares the model. Catchwind only offers AISpeech on Macs with at least 16 GB of memory to leave room for other apps. MLX starts a local helper when you select or test an MLX model. It exits when the model is unloaded.

Open ASR measures the published models on English speech. Local file formats and decoding settings can change the results. For example, [AISpeech’s benchmark](https://huggingface.co/AISpeech/aispeech-ASR-1206-hf) uses beam search. Catchwind uses greedy decoding. Your recordings may give different results.

The [bundled catalog](data/runtime-catalog.json) pins the download revision, size and SHA-256 of every file. Incomplete or damaged downloads cannot become active. If a check fails, keep using your current model and retry. If a folder is in the way, **Models → Show in Finder** lets you inspect it.

Cohere supports English, French, German, Italian, Spanish, Portuguese, Greek, Dutch, Polish, Chinese, Japanese, Korean, Vietnamese and Arabic. The catalog compares the English results for Parakeet. For dictation, the app offers the languages the loaded model reports. See the [license notices](THIRD_PARTY_NOTICES.md) for publishers and terms.

### New downloads between app versions

**Leaderboard → Check Now** checks for reviewed additions to **Models**. If the check fails, the last verified list stays available. Only the list refreshes automatically. You choose when to download or switch models.

The [signed additions](data/catalog-additions.json) include Odesa 1 Mini and Musci ASR Qwen 1019. Both use MLX with the publisher’s BF16 weights. Each needs a 4.09 GB download and at least 16 GB of memory. Catchwind offers both for English dictation.

The list also includes an 850 MB Q8 GGUF for Qwen3 ASR 0.6B, tested in English with transcribe.cpp. The 713 MB MLX version remains available in full builds. Both use the same published score. Use **Compare** to measure local speed.

An update can describe a compatible speech GGUF, a Phonon Core ML export, a supported Sherpa package or a checkpoint matching either [Qwen layout](Engines/CatchwindMLX/README.md). Sherpa also accepts reviewed English offline transducers with `encoder.onnx`, `decoder.onnx`, `joiner.onnx` and `tokens.txt`. The generic transducer expects 16 kHz audio, 80 feature bins and plain output. SpeedASR has its own punctuation rules. New decoders or unsupported tokenizer conventions still need an app update.

### Try a local GGUF

1. Get a trusted, single-file speech recognition GGUF converted for
   transcribe.cpp. Check the publisher and license. Other GGUF formats,
   chat models, model directories and remote APIs aren't supported.
2. In **Models → Import GGUF…**, select the downloaded file. Catchwind
   copies it, computes its SHA-256 digest and runs a short English
   transcription in a separate process. Allow space for the copy. A file
   that cannot load, returns no words or takes over two minutes to test
   won't replace your current model. This is a compatibility check. Only
   import files you trust.
3. Choose **Use** or, if another model is in use, try **Compare** first.
   It times both models and uses the optional recordings in **Leaderboard** to
   count word errors. **Revert** returns to your previous installed model.
   Deleting an imported copy leaves the source file alone.

These Q8_0 conversions transcribed the bundled English sample with the
0.6.0 engine on Apple silicon. Follow each model card for its terms and
the exact revision tested.

| Model | Tested file |
| --- | --- |
| [Nemotron Labs Unified ASR 0.6B](https://huggingface.co/handy-computer/nemotron-labs-unified-asr-0.6b-gguf/tree/b4e9896606dea32ab54d35ad8751e54864fb1af2) | `nemotron-labs-unified-asr-0.6b-Q8_0.gguf` |
| [Granite Speech 5.0 470M TurboCTC](https://huggingface.co/handy-computer/granite-speech-5.0-470m-turboctc-gguf/tree/0cf5be9f4bcd479989e6a24d142094d34d552daa) | `granite-speech-5.0-470m-turboctc-Q8_0.gguf` |
| [Moonshine Tiny](https://huggingface.co/handy-computer/moonshine-tiny-gguf/tree/c71a93b8f1cb2b7f7336f31bb54bc96960c16f41) | `moonshine-tiny-Q8_0.gguf` |

A successful probe only shows that the engine returned text for one
clip. Language coverage, accuracy and speed vary. New architectures may
need an engine update. Radar cannot score an unlisted file by its name.
An exact match for a pinned file keeps the catalog identity.

## Radar

### Data source

`radar/v1.json` is built by `scripts/radar/import_leaderboard.py` from the public
Gradio config of the Open ASR Leaderboard Space (`hf-audio/open_asr_leaderboard`).
GitHub Actions schedules the public leaderboard refresh once a day at 07:17 UTC.
It tests the importer first and commits the manifest only when it changes.
The app ships a copy and refreshes it from the repository (see Privacy).

In a private copy, use **Actions → radar → Run workflow** for a single check.
Scheduled runs are off by default. To allow a limited set, set
`RADAR_PRIVATE_SCHEDULE` to one of the two UTC schedules in
[`radar.yml`](.github/workflows/radar.yml) and `RADAR_PRIVATE_LAST_RUN` to
the last allowed workflow run number. Both conditions must match. Skipped and
manual runs count toward that limit.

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
last checked Open ASR successfully. The first successful import each UTC day records a check even if all scores are unchanged. Failed imports leave the last verification date intact.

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

For GGUF discovery, the importer downloads `catalog.db` for the bundled transcribe.cpp version and the latest version if newer. It lists known conversions, their file sizes and timings on some Macs. Other engines use the reviewed packages in the app catalog. When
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

### How current the results are

**Leaderboard** separates the date Open ASR published its scores, the time Catchwind verified them against the source and the last sync on this Mac. **Check Now** fetches the latest verified results. It does not trigger a new upstream benchmark.

If verification is missing or more than 36 hours old, the app warns you even after a successful sync. After a failed sync it keeps the last usable scores, shows the failure and retries in 15 minutes. The app rejects an older response.

If the saved and bundled manifests have the same `generatedAt`, the app uses the
one with the later `checkedAt`.

### Joining rows to the catalog

Each catalog entry has a `leaderboardId`, the Hugging Face repo in the row's
model link. The importer joins on it. A matched row carries its pinned file or package
(`runtime`). Other entries stay in the downloaded data for comparison and discovery. Catchwind lists only models this build can run for your selected language. Each model family appears once, even if the catalog has several file sizes. The catalog is reviewed by hand. The app verifies files against their pinned hashes.

A new download can use a score only when a unique open row matches its leaderboard ID and there is no conflicting runtime. If the row names a known bundled package that this Mac cannot run, another verified package can take its place. Scores alone never authorize downloads.

The app verifies an Ed25519 signature over the exact payload of [the separate catalog](radar/catalog-v1.json) and checks package layouts, pinned revisions, hashes, license, hardware and engine versions. Additions are cumulative. A higher sequence must retain all earlier definitions. New revisions need distinct IDs and filenames. The catalog cannot install executable helpers. Existing local imports, downloads and selections survive a refresh.

For a historical compatibility check, run `python3 -B scripts/radar/replay_compatibility.py`. It compares dated engine catalogs and model metadata without downloading weights. A match still needs a real transcription test. For the offline installation and rollback test, set `CATCHWIND_REPLAY_FILES` to a directory holding the original Cohere Transcribe 2 Nano and Qwen3 ASR 0.6B Q8 files under their catalog filenames and run `swift test --filter CatalogReplayTests`.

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
  (Apache-2.0, MIT or CC-BY-4.0), and works with the engine and memory available on this Mac.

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
the Leaderboard tab to 2 GB, 3 GB or no limit (1 GB here is 1 GiB, 1,073,741,824
bytes). A change applies at once. A model that a higher limit lets in still
follows the 48-hour hold and the 14-day cooldown (see Alert rules). Time spent
over the limit counts toward the hold, and lowering the limit does not discard
an alert or a snooze: they return when you raise it again. With the 1 GB limit,
neither Cohere Transcribe 2 file (1.4 GB and 2.35 GB) is suggested. The limit does not hold back a
file smaller than the one you use now. When size is the only thing that
rules out a better model, the Leaderboard tab says so. You can always pick any model
under Models.

The scores are reference numbers from the leaderboard. The menu says so. They
were not measured on your Mac or your voice. The local test below is.

### Local A/B test

Leaderboard speed comes from datacenter GPUs, and leaderboard accuracy comes
from other people's speech. You can test a candidate on your Mac before switching. Choose **Download and Test** in the alert or on the Leaderboard tab.
For a model you already have, choose **Test on This Mac**. Catchwind checks
the local file before comparing the two models. If the file moved or changed,
the test stops so you can choose whether to download a fresh copy.

- **Speed:** on two bundled clips of about 3 and 11 seconds. Each model gets
  one warm-up run and five timed runs per clip, and the app takes the median.
  Model load time is not counted.
- **Your voice:** if you recorded sentences on the Leaderboard tab > Your
  Voice, each model transcribes every recording once. The app counts word
  errors (substitutions, deletions and insertions) against the sentence you
  read, after lowercasing and removing punctuation and accents. There are six
  sentences of about 15 words each. They include names and product words,
  because that is where models differ in real dictation.

The local test reports "Ready to switch" when all of these hold:

- The 3 second clip is no more than 150 ms slower than with the active model.
- The 11 second clip takes 400 ms or less, or at most 1.25 times the active
  model's time.
- A model suggested for speed also has to be faster on the 11 second clip.
- If you have recordings: the candidate makes no more word errors on them than
  the active model.

If you leave the window while the test runs, the result waits until you come
back. The leaderboard shows the same side-by-side transcripts as **Models → Compare**.
When the error counts differ on a recording, it highlights the words the
models heard differently. The table shows the timings and word error rates
on this Mac. Leaderboard figures appear separately below it.

If a check fails, the sheet tells you which one. You can still choose
**Switch Anyway**. Return and Escape both keep your current model.

Six sentences are a small sample. One word can decide a close result, so the
sheet shows the counts and leaves the choice to you.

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
  The Leaderboard tab says so, and the alert, holds and snoozes return with the
  scores.
- An alert that is already showing stays up across relaunches while it still
  qualifies, even inside the cooldown.

The app checks at launch and every 6 hours. A plus sign on the menu bar icon means a suggestion is ready. Click the icon to see the model and open **Leaderboard**. Turn on **Also send macOS notifications** in that tab for a banner when a verified suggestion is ready. You can switch from the leaderboard at any time, including during the 48-hour wait. A new architecture may require a Catchwind update. Setting the `DICTATION_RADAR_DEMO=1` environment variable or
the `RadarDemo` default skips the hold and cooldown so you can see an alert on
day one.

`DictationRadar --radar-check <active model id> [manifest.json]` prints what the
scorer would suggest for a given active model, with the 1 GB size limit.

## Build from source

Use an Apple silicon Mac, Xcode with Swift 6.4 and Python 3 for the full build. The MLX helper uses prebuilt Metal libraries. Python is only used during the build. With an earlier Swift 6 toolchain, run `./scripts/bundle.sh --without-mlx` to build the other three engines. Run these commands from the repository root.

```sh
./scripts/bundle.sh
open build/Catchwind.app
```

The build verifies pinned speech libraries, builds the [MLX helper](Engines/CatchwindMLX/README.md) and the arm64 app, and includes the catalog, scores, test clips, notices and Sparkle. Local builds use an ad hoc signature and manual updates. macOS may ask for Microphone or Accessibility access again after a rebuild.

## Development

```sh
./scripts/fetch-engine.sh   # get the pinned native speech libraries
swift build
swift test
python3 -m unittest discover -s scripts/radar
python3 -m unittest discover -s Engines/CatchwindMLX/tests
```

A plain SwiftPM build omits the standalone MLX helper. Use the app bundle to test the complete picker.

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

Copyright © 2026 Buddy Hadry. Starting with 0.3.2, Catchwind’s own source code
is licensed under the [Mozilla Public License 2.0](LICENSE). This covers the
app, helper, tests and scripts. Earlier releases retain their MIT license.

This Source Code Form is subject to the terms of the Mozilla Public
License, v. 2.0. If a copy of the MPL was not distributed with this
file, You can obtain one at https://mozilla.org/MPL/2.0/.

For the source matching an installed release, open **About Catchwind → Source code**
or choose the corresponding tag on the [releases page](https://github.com/buddyh/catchwind/releases).
The vendored [transcribe.cpp wrapper](Sources/TranscribeCpp/LICENSE) remains MIT licensed.

Third-party code and model licenses, with attribution, are in
`THIRD_PARTY_NOTICES.md`.
