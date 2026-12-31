"""Replay selected 2021–2026 snapshots against dated transcribe.cpp catalogs and a frozen 0.6.0.

Run with python3 scripts/radar/replay_compatibility.py. Only release databases, Hub file
metadata and small config.json files are read. A match is a lead for a transcription
test, never approval to download a model or a claim that Catchwind shipped it.
"""

from __future__ import annotations

import hashlib
import json
import tempfile
from datetime import date
from pathlib import Path

import engine_catalog as engine

# End-of-day UTC snapshots. Commit dates do not prove when a private repo became public.
# Use the last applicable release at each sampled date, never today's latest release.
# The earliest GitHub release was June 19. Releases before 0.2.4 have no catalog.db.
FIRST_RELEASE = "2026-06-19"
RELEASES = {
    "2026-09-25": ("0.2.4", "795cc0a31c325d53008e6a090ec41473054436319bc0a5bc979d005384105a6c"),
    "2026-10-12": ("0.4.0", "bfee105fb245820fe46460792d7404d1780a76336271b547c3baefac9da636d6"),
    "2026-10-22": ("0.4.1", "8187094b4a42aef75b6de65c2a1a863a0fea84fa74532e58c88cfdc667c4458d"),
    "2026-11-12": ("0.4.2", "8ce93743262bf10c7ed98de9312580af25afbb918690209fb79a01bb0aadeb93"),
    "2026-11-29": ("0.5.2", "7d99645ce6b2856ff09446f718aee6d420504cd83e72d2436ae6ad76f3aae18a"),
    "2026-12-07": ("0.6.0", "b358236ef3a5d44a1a8eed747c0f25d05272a17755ca7d460e26f9c9d22b933e"),
}
NANO = "CohereLabs/cohere-transcribe-2.0-nano"
SNAPSHOTS = [
    # Cutoff, upstream model, metadata revision, relative path to the speech tokenizer.
    ("2021-01-30", "facebook/wav2vec2-base-960h", "5dadc39499236372382065d81328a3f64f3d7512", ""),
    ("2022-09-27", "openai/whisper-tiny", "4c640cdbe0e53a4cf0a25f9fa2bfda6e3eb008bd", ""),
    ("2022-12-05", "openai/whisper-large-v2", "22d9b2b4beae8b03fb34b64cafdb295c1a7eb8aa", ""),
    ("2023-11-07", "openai/whisper-large-v3", "d8411bd4e55c0bca39e60653a0fe26ae8591859a", ""),
    ("2024-10-01", "openai/whisper-large-v3-turbo", "45f16f295c6962175b74b0532b2b7988c5fda8b7", ""),
    ("2025-04-30", "ibm-granite/granite-speech-3.3-8b", "df28cad3b5d02158098eec0d6a2b209aedddf4eb", ""),
    ("2025-05-01", "nvidia/parakeet-tdt-0.6b-v2", "50aec6a056e85b9f95b612df08a2bddc55b58714", ""),
    ("2025-08-08", "nvidia/parakeet-tdt-0.6b-v3", "f89a1584f2502ccf573c266dad43e391adc37b39", ""),
    ("2026-01-29", "Qwen/Qwen3-ASR-0.6B", "deba00eb976b8daf9805ffd5d0fdcd7cafbb21b2", ""),
    ("2026-01-29", "Qwen/Qwen3-ASR-1.7B", "3b93aa0f86f656bb4e09ed0b172344e44ce9b21d", ""),
    ("2026-04-21", "ibm-granite/granite-speech-4.1-2b", "87739851abeee1b5d83f765d343771fa73814227", ""),
    ("2026-07-22", "Qwen/Qwen3-ASR-1.7B-hf", "bcd2b5b7f32b480ab5790554cfa8347f246a14f3", ""),
    ("2026-09-25", "nvidia/parakeet-tdt-0.6b-v3", "541d1f99c6b0c3cd0b11a95167540bb8edefd82b", ""),
    ("2026-09-25", "moondream/parakeet-ultra", "73175eb7aeb0d82f1e2a6b53b3aabc10a90bcd0b", ""),
    ("2026-10-12", "moondream/parakeet-ultra", "73175eb7aeb0d82f1e2a6b53b3aabc10a90bcd0b", ""),
    ("2026-10-16", "Qwen/Qwen3-ASR-0.6B-hf", "7f1569a48a89f3e3f4dc3a5c9d28bddd903bc76c", ""),
    ("2026-10-27", "Musci-research/Musci-ASR-qwen-1019-hf", "0f690ed084edb037f18ba097bb9d58bc7639e7ed", ""),
    ("2026-11-22", "oruk/oruk-fourier-2b", "f702892f52ca911453d0cda796b7f67f45e5f81e", ""),
    ("2026-11-29", "SperoAI/odesa-1-mini", "7762cbf1880bb1a9a6279ec888d5dbbeeacd2349", ""),
    ("2026-12-04", "CohereLabs/cohere-transcribe-2.0", "d076b09d8752ad0773161a63d879195acda18c6d", ""),
    ("2026-12-04", NANO, "50e1dfa3d86467dfab59af160336d410afdbeef7", ""),
    ("2026-12-07", NANO, "50e1dfa3d86467dfab59af160336d410afdbeef7", ""),
    ("2026-12-07", "AISpeech/aispeech-ASR-1206-hf", "c89f24c780f2fe01e806a51d820fde766a44f972", ""),
    ("2026-12-14", "milk-labs/skim-0.5_cohere-transcribe-2.0-nano", "ee475570ebd804e459be2c09dd9e2ca50cad6c04", "02_r2a_w4/"),
    ("2026-12-16", "milk-labs/one-percent_cohere-transcribe-2.0", "5264c6ebb4b96401f6b918cfa4546b2a88e4648d", "processor/"),
]


def catalogs(opener: engine.Opener) -> dict:
    """Verify the published database digests before opening any historical SQLite files."""
    result = {}
    with tempfile.TemporaryDirectory() as folder:
        for version, digest in RELEASES.values():
            _, body = opener(f"{engine.RELEASES}/download/v{version}/catalog.db")
            if hashlib.sha256(body).hexdigest() != digest:
                raise ValueError(f"catalog changed for {version}")
            path = Path(folder).resolve() / f"{version}.db"
            path.write_bytes(body)
            result[version] = engine.read_models(path)
    return result


def bf16_candidate(config: dict, paths: set[str], layout: set[str]) -> bool:
    """Match the large Qwen BF16 dimensions and token IDs before considering native inference."""
    audio, text = config.get("audio_config", {}), config.get("text_config", {})
    return (bool(layout) and layout <= paths and config.get("model_type") == "qwen3_asr"
            and config.get("dtype") == "bfloat16" and config.get("audio_token_id") == 151676
            and config.get("eos_token_id") == [151643, 151645]
            and audio.get("encoder_layers") == 24 and text.get("num_hidden_layers") == 28
            and text.get("hidden_size") == 2048 and text.get("vocab_size") == 151936)


def inspect(day: str, repo: str, revision: str, prefix: str, databases: dict,
            mlx_layout: set[str], opener: engine.Opener) -> dict:
    """Compare discovery and package shape separately. Never run code from the model repo."""
    url = f"https://huggingface.co/api/models/{repo}/revision/{revision}?blobs=true"
    meta = json.loads(opener(url)[1])
    if (meta["id"].casefold() != repo.casefold() or meta["sha"] != revision
            or date.fromisoformat(meta["lastModified"][:10]) > date.fromisoformat(day)):
        raise ValueError(f"{repo} metadata does not match the snapshot")
    files = {s["rfilename"]: s for s in meta["siblings"]}
    config = {}
    if "config.json" in files:
        config = json.loads(opener(f"https://huggingface.co/{repo}/resolve/{revision}/config.json")[1])
    tokenizer = {}
    # Older exports split the vocabulary and merges. NeMo archives may expose none.
    for name in ("tokenizer.json", "tokenizer_config.json", "vocab.json", "merges.txt", "added_tokens.json"):
        if asset := files.get(prefix + name):
            tokenizer[name] = asset["lfs"]["sha256"] if "lfs" in asset else asset["blobId"]
    cutoff = max((d for d in RELEASES if d <= day), default=None)
    then = RELEASES[cutoff][0] if cutoff else None

    def match(version: str) -> str | None:
        found = engine.find_file(databases[version], repo)
        return found[1]["file"] if found else None

    historical = match(then) if then else None
    status = "match" if historical else "no-match"
    if then is None:
        status = "before-first-release" if day < FIRST_RELEASE else "no-release-database"
    return {
        "date": day, "repo": repo, "revision": revision, "engineThen": then,
        "catalogStatusThen": status, "catalogFileThen": historical, "catalogFileFrozen060": match("0.6.0"),
        "publisherGGUFs": sorted(f for f in files if f.endswith(".gguf")),
        "license": (meta.get("cardData") or {}).get("license"),
        "modelType": config.get("model_type"), "tokenizerFileIDs": tokenizer,
        "vocabSize": config.get("vocab_size", config.get("text_config", {}).get("vocab_size")),
        "melBins": config.get("num_mel_bins"), "decoderLayers": config.get("decoder_layers"),
        "mlxBF16Candidate": bf16_candidate(config, set(files), mlx_layout),
    }


def replay(opener: engine.Opener = engine.open_url) -> list[dict]:
    """Use the app's BF16 layout. Tensor names, tokenizer behavior and inference remain untested."""
    root = Path(__file__).resolve().parents[2]
    layouts = json.loads((root / "Engines/CatchwindMLX/model.json").read_bytes())
    files = set(next(m["files"] for m in layouts.values() if m["layout"] == "aispeechBF16"))
    databases = catalogs(opener)
    return [inspect(*case, databases, files, opener) for case in SNAPSHOTS]


if __name__ == "__main__":
    print(json.dumps(replay(), indent=2))
