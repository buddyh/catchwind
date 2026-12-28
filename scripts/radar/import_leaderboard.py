#!/usr/bin/env python3
"""Build radar/v1.json from the Open ASR Leaderboard.

Reads the leaderboard Space's public Gradio config, finds the English results
table by its column names, validates every row, joins the hand-reviewed
runtime catalog, adds best-effort model metadata, and writes one manifest.
Any validation failure exits non-zero and leaves the existing manifest
untouched, so a broken upstream never reaches users.

Standard library only.
"""

from __future__ import annotations

import argparse
import datetime as dt
import html
import json
import logging
import math
import os
import re
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import engine_catalog
from radar_report import build_report

CONFIG_URL = "https://hf-audio-open-asr-leaderboard.hf.space/config"
SPACE_ID = "hf-audio/open_asr_leaderboard"
METADATA_BUDGET = 90  # seconds for all model lookups
MAX_METADATA_LENGTH = 128
MAX_PARAMETERS = 10_000_000_000_000
MAX_WEIGHTS_BYTES = 10**13
SHARD_NAME = re.compile(r"model-(\d+)-of-(\d+)\.safetensors")
NEMO_NAME = re.compile(r"[^/]+\.nemo")
MetadataFetcher = Callable[[str, float], dict]

# Leaderboard column -> manifest key. All nine are required.
DATASETS = {
    "AMI-Cleaned": "ami",
    "Earnings22-Cleaned-AA-chunked": "earnings22",
    "Gigaspeech-Cleaned": "gigaspeech",
    "SPGISpeech": "spgispeech",
    "URGENT24": "urgent24",
    "Voice Arena Monsoon": "monsoon",
    "Voxpopuli-AA-Cleaned": "voxpopuli",
    "Private (scripted)": "private_scripted",
    "Private (conversational)": "private_conversational",
}
# Noisy/reverberant and accented sets: an upgrade must not regress these.
GUARD_SETS = ["urgent24", "monsoon"]

MIN_ROWS = 50
AVERAGE_TOLERANCE = 0.02  # the board rounds per-set scores to 2 decimals
MAX_BAD_ROW_FRACTION = 0.05

TIME_FORMAT = "%Y-%m-%dT%H:%M:%SZ"

log = logging.getLogger("radar")


class ValidationError(Exception):
    pass


def normalize_header(header: str) -> str:
    """Drop arrows, emoji and extra spaces: 'Average WER ⬇️' -> 'average wer'."""
    ascii_only = re.sub(r"[^\x20-\x7e]", "", header.replace("Δ", " delta"))
    return re.sub(r"\s+", " ", ascii_only).strip().lower()


def fetch_config(url: str = CONFIG_URL, attempts: int = 3) -> dict:
    last: Exception | None = None
    for attempt in range(1, attempts + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "dictation-radar-importer"})
            with urllib.request.urlopen(req, timeout=60) as resp:
                return json.load(resp)
        except Exception as exc:  # network errors are retried, then reported
            last = exc
            log.warning("fetch attempt %d failed: %s", attempt, exc)
            time.sleep(2 * attempt)
    raise ValidationError(f"could not fetch leaderboard config: {last}")


def find_english_table(config: dict) -> tuple[list[str], list[list]]:
    required = {"model", "average wer", "rtfx"} | {normalize_header(h) for h in DATASETS}
    matches = []
    for comp in config.get("components", []):
        value = comp.get("props", {}).get("value")
        if not isinstance(value, dict) or "headers" not in value or "data" not in value:
            continue
        headers = [normalize_header(str(h)) for h in value["headers"]]
        if required <= set(headers):
            matches.append((value["headers"], value["data"]))
    if len(matches) != 1:
        raise ValidationError(f"expected exactly one English results table, found {len(matches)}")
    return matches[0]


def find_version(config: dict) -> tuple[str | None, str | None]:
    for comp in config.get("components", []):
        value = comp.get("props", {}).get("value")
        if isinstance(value, str):
            m = re.search(r"Last updated on ([^<(]+?)\s*\(v(\d+\.\d+\.\d+)\)", value)
            if m:
                return m.group(2), m.group(1).strip()
    return None, None


def model_id_from_cell(cell: str) -> str:
    m = re.search(r'href="([^"]+)"', cell)
    href = m.group(1) if m else cell.strip()
    hf = re.match(r"https://huggingface\.co/([^/\s]+/[^/\s?#]+)", href)
    return hf.group(1) if hf else href


def model_name_from_cell(cell: str) -> str | None:
    """The link text, which names the model even when several share one link."""
    m = re.search(r"<a\b[^>]*>(.*?)</a>", cell, re.S)
    text = html.unescape(re.sub(r"<[^>]+>", "", m.group(1))).strip() if m else ""
    return metadata_text(text) if text else None


def model_kind(model_id: str, cell: str = "") -> str:
    """The Space badges open weights even when they link outside the Hub."""
    if 'title="Open weights"' in cell:
        return "open"
    return "api" if "://" in model_id else "open"


def to_float(value) -> float | None:
    try:
        f = float(value)
    except (TypeError, ValueError, OverflowError):
        return None
    return f if math.isfinite(f) else None


MAX_RANK = 10_000


def valid_rank(value) -> int | None:
    """A whole number from 1 to MAX_RANK, else None (the app ranks by position)."""
    f = to_float(value)
    if f is None or f != int(f) or not 1 <= f <= MAX_RANK:
        return None
    return int(f)


def parse_rows(headers: list[str], data: list[list]) -> list[dict]:
    index = {normalize_header(str(h)): i for i, h in enumerate(headers)}
    rows, bad = [], 0
    for raw in data:
        cell = str(raw[index["model"]])
        model_id = model_id_from_cell(cell)
        average = to_float(raw[index["average wer"]])
        scores = {key: to_float(raw[index[normalize_header(col)]]) for col, key in DATASETS.items()}
        reasons = []
        if average is None or not 0 <= average <= 100:
            reasons.append("average missing or out of range")
        if any(v is None or not 0 <= v <= 100 for v in scores.values()):
            reasons.append("a per-set score is missing or out of range")
        elif average is not None and abs(sum(scores.values()) / len(scores) - average) > AVERAGE_TOLERANCE:
            reasons.append("average does not match the nine sets")
        if reasons:
            bad += 1
            log.warning("skipping %s: %s", model_id, "; ".join(reasons))
            continue
        rank = valid_rank(raw[index["rank"]]) if "rank" in index else None
        rows.append({
            "leaderboardId": model_id,
            "rank": rank,
            "averageWER": average,
            "rtfx": to_float(raw[index["rtfx"]]),
            "scores": scores,
            "kind": model_kind(model_id, cell),
            "name": model_name_from_cell(cell),
        })
    if len(rows) < MIN_ROWS:
        raise ValidationError(f"only {len(rows)} valid rows, expected at least {MIN_ROWS}")
    if bad > MAX_BAD_ROW_FRACTION * len(data):
        raise ValidationError(f"{bad} of {len(data)} rows failed validation")
    return rows


def join_catalog(rows: list[dict], catalog: dict) -> list[dict]:
    by_id: dict[str, list[dict]] = {}
    for row in rows:
        by_id.setdefault(row["leaderboardId"], []).append(row)
    models = []
    seen = set()
    for entry in catalog["models"]:
        if entry["leaderboardId"] in seen:
            continue  # another file of the same model; the app adds it from its own catalog
        matches = by_id.get(entry["leaderboardId"], [])
        if len(matches) != 1:
            # One renamed or duplicated row must not stop the refresh. Its rows
            # still go in below, with no runtime.
            log.warning("catalog model %s matched %d leaderboard rows (expected 1); leaving it out",
                        entry["id"], len(matches))
            continue
        seen.add(entry["leaderboardId"])
        runtime = {k: entry[k] for k in ("id", "leaderboardId", "displayName", "license", "languages", "minEngine",
                                         "quant", "file", "revision", "url", "sha256", "bytes")}
        # Preserve the complete pinned file list. Old clients ignore this extra field
        # and cannot propose the package because it is absent from their own catalog.
        for key in ("assets", "minimumMemoryGiB"):
            if key in entry:
                runtime[key] = entry[key]
        models.append({**matches[0], "runtime": runtime})
    if not models:
        raise ValidationError("no catalog model matched exactly one leaderboard row")
    # Rows with no runnable artifact stay in the manifest so the app can tell
    # "better model exists but can't run yet" apart from "nothing better".
    for row in rows:
        if row["leaderboardId"] not in seen:
            models.append({**row, "runtime": None})
    # Ties keep the leaderboard's own order.
    models.sort(key=lambda m: (m["averageWER"], m["rank"] if m["rank"] is not None else MAX_RANK + 1,
                               m["leaderboardId"]))
    return models


def fetch_metadata(model_id: str, timeout: float) -> dict:
    """Read a public Hugging Face model record without credentials."""
    url = "https://huggingface.co/api/models/" + urllib.parse.quote(model_id) + "?blobs=true"
    req = urllib.request.Request(url, headers={"User-Agent": "dictation-radar-importer"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)


def metadata_text(value: object) -> str | None:
    """Printable Unicode excludes controls and unpaired UTF-16 surrogates."""
    if isinstance(value, str) and len(value) <= MAX_METADATA_LENGTH and value.isprintable():
        return value.strip() or None
    return None


def weights_bytes(siblings: object) -> int | None:
    """Size of one published copy of the weights, or None when that is unclear.

    A repository often holds the same model in several formats, so summing every
    file would overstate it. Only the standard names in the top folder count.
    """
    if not isinstance(siblings, list):
        return None
    files = [s for s in siblings if isinstance(s, dict) and isinstance(s.get("rfilename"), str)]
    chosen = [s for s in files if s["rfilename"] == "model.safetensors"]
    if not chosen:
        parts = [(m, s) for s in files if (m := SHARD_NAME.fullmatch(s["rfilename"]))]
        chosen = [s for _, s in parts]
        # A missing part, or two sets, would give a wrong total.
        if parts and (len({m[2] for m, _ in parts}) != 1 or len(parts) != int(parts[0][0][2])):
            return None
    if not chosen:
        chosen = [s for s in files if NEMO_NAME.fullmatch(s["rfilename"])]
        if len(chosen) != 1:
            return None
    sizes = [s.get("size") for s in chosen]
    return sum(sizes) if all(type(size) is int and size > 0 for size in sizes) else None


def validated_metadata(model_id: str, created: object, license_id: object, total: object,
                       weights: object = None) -> dict:
    """Validate each optional field independently before serializing to UTF-8."""
    released = None
    if created is not None:
        if timestamp := metadata_text(created):
            try:
                released = dt.datetime.fromisoformat(timestamp.removesuffix("Z")).date().isoformat()
            except ValueError:
                pass
        if released is None:
            log.warning("invalid released date for %s", model_id)

    license_name = metadata_text(license_id)
    if license_name:
        license_name = metadata_text(license_name.lower())
    if license_id is not None and license_name is None:
        log.warning("invalid license for %s", model_id)

    if total is not None and not (type(total) is int and 0 < total <= MAX_PARAMETERS):
        log.warning("invalid parameters for %s", model_id)
        total = None
    if weights is not None and not (type(weights) is int and 0 < weights <= MAX_WEIGHTS_BYTES):
        log.warning("invalid weights size for %s", model_id)
        weights = None
    return {"released": released, "license": license_name, "parameters": total, "weightsBytes": weights}


def model_metadata(record: dict, model_id: str = "model") -> dict:
    """Keep only stable fields that the Swift manifest can decode."""
    card = record.get("cardData")
    license_id = card.get("license") if isinstance(card, dict) else None
    tags = record.get("tags")
    if not metadata_text(license_id) and isinstance(tags, list):
        for tag in tags:
            if isinstance(tag, str) and tag.startswith("license:"):
                if metadata_text(tag[8:]):
                    license_id = tag[8:]
                    break
                log.warning("invalid license tag for %s", model_id)

    tensors = record.get("safetensors")
    total = tensors.get("total") if isinstance(tensors, dict) else None
    return validated_metadata(model_id, record.get("createdAt"), license_id, total,
                              weights_bytes(record.get("siblings")))


def enrich_models(models: list[dict], fetcher: MetadataFetcher | None,
                  previous: dict | None = None) -> None:
    """Classify every row, sharing one optional lookup per repository."""
    by_id: dict[str, list[dict]] = {}
    for model in models:
        model_id = model["leaderboardId"]
        kind = model.pop("kind", None) or model_kind(model_id)
        model.update(kind=kind, released=None, license=None, parameters=None, weightsBytes=None)
        if kind == "open" and "://" not in model_id:
            by_id.setdefault(model_id, []).append(model)
    if fetcher is None:
        return

    published = (previous or {}).get("models")
    prior_by_id = {}
    if isinstance(published, list):
        prior_by_id = {m["leaderboardId"]: m for m in published
                       if isinstance(m, dict) and isinstance(m.get("leaderboardId"), str)}
    deadline = time.monotonic() + METADATA_BUDGET

    def lookup(model_id: str) -> dict:
        remaining = deadline - time.monotonic()
        try:
            if remaining <= 0:
                raise TimeoutError("metadata budget exhausted")
            return model_metadata(fetcher(model_id, min(10, remaining)), model_id)
        except Exception as exc:  # A single unavailable or malformed record is optional.
            if isinstance(exc, urllib.error.HTTPError):
                exc.close()
            log.warning("metadata unavailable for %s: %s", model_id, exc)
            prior = prior_by_id.get(model_id, {})
            return validated_metadata(model_id, prior.get("released"), prior.get("license"),
                                      prior.get("parameters"), prior.get("weightsBytes"))

    with ThreadPoolExecutor(max_workers=4) as pool:
        for matches, metadata in zip(by_id.values(), pool.map(lookup, by_id)):
            for model in matches:
                model.update(metadata)


def build_manifest(config: dict, catalog: dict, now: dt.datetime,
                   fetcher: MetadataFetcher | None = None, previous: dict | None = None) -> dict:
    headers, data = find_english_table(config)
    version, updated = find_version(config)
    if version is None:
        raise ValidationError("leaderboard version not found")
    rows = parse_rows(headers, data)
    models = join_catalog(rows, catalog)
    enrich_models(models, fetcher, previous)
    return {
        "schema": 1,
        "generatedAt": now.strftime(TIME_FORMAT),  # when the content last changed
        "checkedAt": now.strftime(TIME_FORMAT),  # when the leaderboard was last checked
        "source": {
            "name": "Open ASR Leaderboard",
            "space": SPACE_ID,
            "leaderboardVersion": version,
            "lastUpdated": updated,
            "rowsRead": len(data),
            "rowsValid": len(rows),
        },
        "engine": {"name": catalog["engine"], "version": catalog["engineVersion"]},
        "datasets": list(DATASETS.values()),
        "guardSets": GUARD_SETS,
        "models": models,
    }


def same_content(a: dict, b: dict) -> bool:
    strip = lambda m: {k: v for k, v in m.items() if k not in ("generatedAt", "checkedAt")}
    return strip(a) == strip(b)


def heartbeat_due(previous: dict, now: dt.datetime) -> bool:
    """Publish proof of the first successful check each UTC day, even if scores are unchanged."""
    try:
        checked = dt.datetime.strptime(previous["checkedAt"], TIME_FORMAT).replace(tzinfo=dt.timezone.utc)
    except (KeyError, TypeError, ValueError):
        return True
    # A rolling 24-hour cutoff would skip a day if the previous run started late.
    return checked > now or checked.date() != now.astimezone(dt.timezone.utc).date()


def write_atomic(path: Path, manifest: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".radar-", suffix=".json")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, path)


def publish(out: Path, manifest: dict, previous: dict | None, now: dt.datetime) -> None:
    """Write the manifest if its content changed or its checkedAt is due."""
    if previous is not None and same_content(previous, manifest):
        log.info("no change since the last manifest (%s)", manifest["source"]["leaderboardVersion"])
        if not heartbeat_due(previous, now):
            return
        log.info("updating checkedAt only")
        manifest["generatedAt"] = previous.get("generatedAt", manifest["generatedAt"])
    write_atomic(out, manifest)
    log.info("wrote %s: %d models, leaderboard v%s",
             out, len(manifest["models"]), manifest["source"]["leaderboardVersion"])


def main(argv: list[str] | None = None, *, fetcher: MetadataFetcher = fetch_metadata,
         engine_loader=engine_catalog.load) -> int:
    root = Path(__file__).resolve().parents[2]
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--out", type=Path, default=root / "radar/v1.json")
    parser.add_argument("--catalog", type=Path, default=root / "data/runtime-catalog.json")
    parser.add_argument("--config-file", type=Path, help="read a saved Space config instead of fetching")
    parser.add_argument("--report", type=Path, help="also write missing and promising models to this file")
    parser.add_argument("--no-metadata", action="store_true", help="skip Hugging Face model lookups")
    args = parser.parse_args(argv)

    logging.basicConfig(level=logging.INFO, format="%(asctime)s | %(levelname)s | %(message)s")
    try:
        config = json.loads(args.config_file.read_text()) if args.config_file else fetch_config()
        catalog = json.loads(args.catalog.read_text())
        previous = None
        if args.out.exists():
            try:
                previous = json.loads(args.out.read_text(encoding="utf-8"))
                if not isinstance(previous, dict):
                    raise ValueError("expected a manifest object")
            except ValueError:
                log.warning("existing manifest is unreadable; replacing it")
                previous = None
        manifest = build_manifest(config, catalog, now,
                                  fetcher=None if args.no_metadata else fetcher, previous=previous)
    except (ValidationError, KeyError, ValueError, OSError) as exc:
        log.error("not writing %s: %s", args.out, exc)
        return 1

    publish(args.out, manifest, previous, now)
    # Last, so a report problem can never hold back the manifest.
    if args.report:
        engine = None
        if not args.no_metadata:
            try:
                engine = engine_loader(catalog["engineVersion"])
            except Exception as exc:  # the report still works on accuracy alone
                log.warning("engine catalog unavailable: %s", exc)
        try:
            write_atomic(args.report, build_report(manifest, catalog, now.strftime(TIME_FORMAT), engine))
        except (KeyError, TypeError, ValueError, OSError) as exc:
            log.error("could not write the report %s: %s", args.report, exc)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
