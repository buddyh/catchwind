# CatchwindMLX

A local Qwen3-ASR 0.6B 4-bit worker for Apple silicon Macs. The host starts one process when the model is selected. Closing its input releases the model and exits. No service, network connection, temporary audio file or runtime Python installation is required.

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

Pass a directory containing the five files listed in [model.json](model.json) as the only argument. The worker verifies file sizes and hashes before loading. Use a stable directory for the lifetime of the process. The loader only opens those five names. It assembles the tokenizer in memory. No weights are included in this package.

The wire is binary and sequential. Every reply is a little-endian UInt32 byte length followed by UTF-8 bytes. The first reply contains `READY` after model warmup. Allow for cold shader preparation.

Each request contains a little-endian UInt32 sample count from 1 through 480000, two lowercase ASCII language bytes such as `en`, and exactly that many finite Float32 samples, little-endian, mono, 16 kHz. Accepted language codes are in [Packet.swift](Sources/Packet.swift). One reply follows each request. A zero-byte reply means no transcript. A closed input between requests ends the process normally. Malformed packets, unsupported language codes and load failures close the channel with nonzero exit status. Discard the child on failure.

## Verify

Use a 16-bit mono 16 kHz PCM WAV and its known transcript. For cross-window coverage, supply a second clip so both clips together total between 7 and 14 seconds.

```sh
python3 tests/protocol.py "$work/payload/Contents/Helpers/CatchwindMLX" \
  "$MODEL_DIR" "$FIRST_WAV" --expect "$FIRST_TRANSCRIPT" \
  --second-wav "$SECOND_WAV" --second-expect "$SECOND_TRANSCRIPT"
```

The test blocks network access and makes the model directory read-only for the helper. It checks the transcript words, silence, repeated requests, bad inputs, altered assets, clean shutdown and the binary output channel.

## Source selection

[prepare.py](prepare.py) selects seven pinned projects and three prebuilt MLX frameworks. The scratch copy of Swift Transformers exposes its existing JSON byte parser and omits the Hub download APIs. The scratch copy of MLX Audio keeps the Qwen3-ASR implementation, builds the tokenizer in memory and reads one named weights file. The original source trees stay untouched. [Third-party notices](THIRD_PARTY_NOTICES.txt) include these changes and the licenses for the selected libraries.
