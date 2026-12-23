"""Read the model catalog that each transcribe.cpp release publishes.

It says which models the engine runs, the size of each file and how fast it is
on real Macs. The daily job uses it to propose entries for
data/runtime-catalog.json. A person reviews every proposal, so nothing here can
change what the app downloads. Standard library only.
"""

from __future__ import annotations

import hashlib
import json
import logging
import math
import re
import sqlite3
import tempfile
import time
import urllib.parse
import urllib.request
from collections.abc import Callable
from pathlib import Path

RELEASES = "https://github.com/handy-computer/transcribe.cpp/releases"
OWNER = "handy-computer/"
MAX_DB_BYTES = 50_000_000
DOWNLOAD_SECONDS = 60
QUERY_SECONDS = 10
QUANTS = ("Q8_0", "Q4_K_M")  # the first one that exists is proposed
MACHINES = {"m1": "Apple M1", "m4": "Apple M4", "m4-max": "Apple M4 Max"}
CLIP = "jfk"  # 11 seconds, the clip the app's own test uses
LICENSES = {"apache-2.0": "Apache-2.0", "mit": "MIT", "cc-by-4.0": "CC-BY-4.0"}

VERSION = re.compile(r"\d+\.\d+\.\d+")
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,99}")
REPO = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,99}/[A-Za-z0-9][A-Za-z0-9._-]{0,99}")
FILE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,120}\.gguf")
LANGUAGE = re.compile(r"[a-z]{2,3}")
SHA256 = re.compile(r"[0-9a-f]{64}")
REVISION = re.compile(r"[0-9a-f]{40}")

log = logging.getLogger("radar")
Opener = Callable[[str], tuple[str, bytes]]


def open_url(url: str) -> tuple[str, bytes]:
    """The final address after redirects, and the body."""
    request = urllib.request.Request(url, headers={"User-Agent": "dictation-radar-importer"})
    with urllib.request.urlopen(request, timeout=20) as response:
        deadline = time.monotonic() + DOWNLOAD_SECONDS  # the timeout above is for each read
        body = bytearray()
        while chunk := response.read1(65536):
            body += chunk
            if len(body) > MAX_DB_BYTES:
                raise ValueError(f"{url} is too large")
            if time.monotonic() > deadline:
                raise TimeoutError(f"{url} took too long")
        return response.geturl(), bytes(body)


def version_key(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def latest_version(opener: Opener = open_url) -> str:
    """The newest release, from where its page redirects to. Needs no API token."""
    address, _ = opener(f"{RELEASES}/latest")
    tag = address.rstrip("/").rsplit("/", 1)[-1].removeprefix("v")
    if not VERSION.fullmatch(tag):
        raise ValueError(f"unexpected release address {address!r}")
    return tag


def read_models(db: Path) -> dict[str, dict]:
    """Speech-to-text models in English, by lower-case original repository."""
    models = {}
    connection = sqlite3.connect(f"{db.as_uri()}?mode=ro", uri=True)
    # The file is untrusted. A view could hide a query that never ends.
    deadline = time.monotonic() + QUERY_SECONDS
    connection.set_progress_handler(lambda: time.monotonic() > deadline, 10_000)
    try:
        rows = connection.execute(
            "SELECT m.variant, m.display_name, m.license_spdx, m.upstream_repo, m.published_repo FROM models m "
            "JOIN capabilities c ON c.variant = m.variant AND c.capability = 'transcribe' AND c.supported = 1 "
            "ORDER BY m.variant").fetchall()
        for variant, display_name, license_id, upstream, published in rows:
            if not (isinstance(upstream, str) and REPO.fullmatch(upstream)
                    and isinstance(published, str) and REPO.fullmatch(published) and published.startswith(OWNER)
                    and isinstance(variant, str) and NAME.fullmatch(variant)):
                continue
            languages = [r[0] for r in connection.execute(
                "SELECT lang FROM model_languages WHERE variant = ? ORDER BY lang", (variant,))]
            languages = [code for code in languages if isinstance(code, str) and LANGUAGE.fullmatch(code)]
            files = {quant: (name, size) for quant, name, size in connection.execute(
                "SELECT quant, filename, size_bytes FROM downloads WHERE variant = ?", (variant,))}
            quant = next((q for q in QUANTS if q in files), None)
            if "en" not in languages or quant is None:
                continue
            name, size = files[quant]
            if not (isinstance(name, str) and FILE.fullmatch(name) and type(size) is int and size > 0):
                continue
            speeds = {}
            for machine, ms in connection.execute(
                    "SELECT machine, total_ms FROM speed WHERE variant = ? AND quant = ? AND sample = ? "
                    "AND backend = 'metal'", (variant, quant, CLIP)):
                if machine in MACHINES and isinstance(ms, (int, float)) and math.isfinite(ms) and ms > 0:
                    speeds[MACHINES[machine]] = round(float(ms), 1)
            models[upstream.casefold()] = {
                "id": variant.lower(), "displayName": str(display_name), "license": str(license_id).casefold(),
                "languages": ["en", *(code for code in languages if code != "en")],
                "repo": published, "quant": quant, "file": name, "bytes": size, "speeds": speeds,
            }
    finally:
        connection.close()
    return models


def fetch_models(version: str, opener: Opener = open_url) -> dict[str, dict]:
    base = f"{RELEASES}/download/v{version}/catalog.db"
    _, body = opener(base)
    _, checksum = opener(base + ".sha256")
    # Same source as the file, so this only catches a broken download.
    if checksum.decode("ascii").split()[:1] != [hashlib.sha256(body).hexdigest()]:
        raise ValueError(f"checksum mismatch for the {version} catalog")
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder).resolve() / "catalog.db"
        path.write_bytes(body)
        return read_models(path)


def load(pinned: str, opener: Opener = open_url) -> dict:
    """Models the pinned engine runs, plus those only a newer release runs."""
    models = {key: {**model, "minEngine": pinned} for key, model in fetch_models(pinned, opener).items()}
    latest = latest_version(opener)
    if version_key(latest) > version_key(pinned):
        for key, model in fetch_models(latest, opener).items():
            models.setdefault(key, {**model, "minEngine": latest})
    return {"pinned": pinned, "latest": latest, "models": models}


def name_key(repository: str) -> str:
    """The same for a model and its "-hf" copy, which its makers publish for another toolkit."""
    return repository.casefold().removesuffix("-hf")


def find_file(models: dict[str, dict], repository: str) -> tuple[str, dict] | None:
    """The engine's file for a repository, and the repository it was made from. An exact name comes first."""
    key = name_key(repository)
    for name in (repository.casefold(), key, key + "-hf"):
        if name in models:
            return name, models[name]
    return None


def catalog_entry(leaderboard_id: str, model: dict, opener: Opener = open_url) -> dict:
    """A ready-to-review entry, pinned to the current revision and its hash."""
    _, body = opener("https://huggingface.co/api/models/" + urllib.parse.quote(model["repo"]) + "?blobs=true")
    record = json.loads(body)
    revision = record["sha"]
    matches = [s for s in record["siblings"] if s["rfilename"] == model["file"]]
    if len(matches) != 1:
        raise ValueError(f"{model['file']} is not in {model['repo']}")
    sha256, size = matches[0]["lfs"]["sha256"], matches[0]["size"]
    if not (REVISION.fullmatch(revision) and SHA256.fullmatch(sha256) and type(size) is int and size > 0
            and REPO.fullmatch(leaderboard_id)):
        raise ValueError(f"unexpected record for {model['repo']}")
    return {
        "id": model["id"],
        "leaderboardId": leaderboard_id,
        "displayName": "".join(c for c in model["displayName"] if c.isascii() and (c.isalnum() or c in " ._-"))[:60],
        "license": LICENSES[model["license"]],
        "languages": model["languages"],
        "minEngine": model["minEngine"],
        "quant": model["quant"],
        "file": model["file"],
        "revision": revision,
        "url": f"https://huggingface.co/{model['repo']}/resolve/{revision}/{model['file']}",
        "sha256": sha256,
        "bytes": size,
    }
