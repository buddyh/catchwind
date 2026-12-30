# CatchwindMLX

A local speech worker for Apple silicon Macs. It runs Qwen3-ASR 0.6B in 4-bit MLX format and AISpeech ASR 1206 in its original BF16 Transformers format. The host starts one process when the model is selected. Closing its input releases the model and exits. No service, network connection, temporary audio file or runtime Python installation is required.

## Build

Use Xcode with Swift 6.4, Python 3 and a dedicated scratch directory. Run from this directory.

```sh
work="$(mktemp -d)"
zsh compile.sh "$work"
zsh stage.sh "$work" "$work/payload"
```

The source package compiles with a macOS 14 deployment target. The first build downloads the public archives named in [inputs.json](inputs.json) and verifies SHA-256 before extraction. Subsequent builds reuse the same scratch directory. A change to the lock or preparation script requires new scratch. Metal shaders are already present in the official MLX Swift frameworks.

Merge the staged `Contents` subtree into the app during assembly. It contains `Helpers/CatchwindMLX`, three frameworks, Swift compatibility libraries selected by Xcode and `Resources/CatchwindMLX-Licenses.txt`. The helper resolves its frameworks relative to its executable.

## Local inference

For bundled models, pass the local directory as the only argument. [model.json](model.json) defines the accepted files for each layout. The build reads sizes, hashes and languages from the [app catalog](../../data/runtime-catalog.json). No weights are included in this package.

For an additional checkpoint, Catchwind authenticates the signed catalog and passes the selected definition as a second argument encoded in base64. The worker trusts the host to authorize that definition. It checks the directory name, matches one of the two built-in layouts, restricts languages to the matching template and verifies every file size and digest. A new entry cannot replace a bundled checkpoint. A definition inside the model folder has no authority.

The decoder reads each package’s vocabulary. It expects Qwen chat and audio markers, along with the stop tokens `<|im_end|>` (151645) and `<|endoftext|>` (151643). The worker rejects mismatches before transcription. An export that passes these checks still needs a real audio test before inclusion.

Qwen3-ASR uses the five-file MLX conversion and assembles its tokenizer in memory. AISpeech uses four files including the publisher’s tokenizer. Its 707 tensors are mapped to Qwen names in memory. The original weights stay unchanged. AISpeech supports English only. The local decoder is greedy. The [publisher’s benchmark](https://huggingface.co/AISpeech/aispeech-ASR-1206-hf) used three beams on an H200.

The wire is binary and sequential. Every reply is a little-endian UInt32 byte length followed by UTF-8 bytes. The first reply contains `READY` after model warmup. Allow for cold shader preparation.

The worker splits audio near quiet points around 15-second boundaries. It checks the 384-token limit separately for every segment. A segment that reaches the limit is decoded again in smaller parts. If a split cannot leave at least one second on both sides, the worker closes the channel with an error before returning any part of that request.

Each request contains a little-endian UInt32 sample count from 1 through 480000, two lowercase ASCII language bytes such as `en`, and exactly that many finite Float32 samples, little-endian, mono, 16 kHz. The worker checks each code against the selected model. Filipino uses `tl` on the wire for the catalog code `fil`. Cantonese (`yue`) cannot fit in the two-byte field. One reply follows each request. A zero-byte reply means no transcript. A closed input between requests ends the process normally. Malformed packets, unsupported language codes and load failures close the channel with nonzero exit status. Discard the child on failure.

## Verify

Test segment spacing, nested retries and failure at the minimum window size without downloading a model.

```sh
swiftc Sources/Transcript.swift tests/TranscriptTests.swift -o "$work/test-transcript"
"$work/test-transcript"
```

Use a 16-bit mono 16 kHz PCM WAV and its known transcript. For cross-window coverage, supply a second clip so both clips together total between 7 and 14 seconds.

```sh
python3 tests/protocol.py "$work/payload/Contents/Helpers/CatchwindMLX" \
  "$MODEL_DIR" "$FIRST_WAV" --expect "$FIRST_TRANSCRIPT" \
  --second-wav "$SECOND_WAV" --second-expect "$SECOND_TRANSCRIPT"
```

The test blocks network access and makes the model directory read-only for the helper. It checks the transcript words, silence, repeated requests, bad inputs, altered assets, clean shutdown and the binary output channel.

## Source selection

[prepare.py](prepare.py) selects seven pinned projects and three prebuilt MLX frameworks. The scratch copy of Swift Transformers exposes its existing JSON byte parser and omits the Hub download APIs. The scratch copy of MLX Audio keeps the Qwen3-ASR implementation and uses [QwenLayout.swift](Adapter/QwenLayout.swift) to open one verified checkpoint. The original source trees stay untouched. [Third-party notices](THIRD_PARTY_NOTICES.txt) include these changes and the licenses for the selected libraries.
