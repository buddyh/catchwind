"""Replay selected 2026 releases against dated transcribe.cpp catalogs and a frozen 0.6.0.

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
RELEASES = {
    "2026-10-12": ("0.4.0", "bfee105fb245820fe46460792d7404d1780a76336271b547c3baefac9da636d6"),
    "2026-10-22": ("0.4.1", "8187094b4a42aef75b6de65c2a1a863a0fea84fa74532e58c88cfdc667c4458d"),
    "2026-11-12": ("0.4.2", "8ce93743262bf10c7ed98de9312580af25afbb918690209fb79a01bb0aadeb93"),
    "2026-11-29": ("0.5.2", "7d99645ce6b2856ff09446f718aee6d420504cd83e72d2436ae6ad76f3aae18a"),
    "2026-12-07": ("0.6.0", "b358236ef3a5d44a1a8eed747c0f25d05272a17755ca7d460e26f9c9d22b933e"),
}
NANO = "CohereLabs/cohere-transcribe-2.0-nano"
SNAPSHOTS = [
    # Cutoff, upstream model, metadata revision, relative path to the speech tokenizer.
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
    for name in ("tokenizer.json", "tokenizer_config.json"):
        asset = files[prefix + name]
        tokenizer[name] = asset["lfs"]["sha256"] if "lfs" in asset else asset["blobId"]
    then, _ = RELEASES[max(d for d in RELEASES if d <= day)]

    def match(version: str) -> str | None:
        found = engine.find_file(databases[version], repo)
        return found[1]["file"] if found else None

    return {
        "date": day, "repo": repo, "revision": revision, "engineThen": then,
        "catalogFileThen": match(then), "catalogFileFrozen060": match("0.6.0"),
        "publisherGGUFs": sorted(f for f in files if f.endswith(".gguf")),
        "license": (meta.get("cardData") or {}).get("license"),
        "modelType": config.get("model_type"), "tokenizerFileIDs": tokenizer,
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
