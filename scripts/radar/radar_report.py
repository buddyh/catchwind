"""Find what a person should look at after an import.

Lists catalog models that no longer match the leaderboard, and models that are
not in the catalog but look good enough to add. Standard library only.
"""

from __future__ import annotations

import logging
import math

import engine_catalog

# These mirror RadarPolicy in Sources/DictationCore/RadarScorer.swift.
# A test compares them with the Swift file.
MAX_BYTES = 1_073_741_824  # 1 GiB
ALLOWED_LICENSES = {"apache-2.0", "mit", "cc-by-4.0"}
MIN_ABSOLUTE_GAIN = 0.50
MIN_RELATIVE_GAIN = 0.08
MIN_SET_WINS = 6
MAX_GUARD_REGRESSION = 0.50
MAX_ACCURACY_LOSS = 0.15
MAX_TIME_RATIO = 0.67
MIN_TIME_SAVED_MS = 100.0
MAX_GROWTH_RATIO = 1.25
MAX_SIZE_RATIO = 0.67
MIN_BYTES_SAVED = 200_000_000
MAX_SLOWDOWN_RATIO = 1.25

# Only for the report: bigger models are unlikely to run well on a laptop.
MAX_PROMISING_PARAMETERS = 3_000_000_000

log = logging.getLogger("radar")


def round3(value: float) -> float:
    """Round halves away from zero, like Swift's rounded()."""
    return math.copysign(math.floor(abs(value) * 1000 + 0.5) / 1000, value)


def accuracy_win(new: dict, old: dict, datasets: list[str], guard_sets: list[str]) -> tuple[float, int] | None:
    """The accuracy rule in RadarScorer.swift: (gain, set wins), or None."""
    gain = round3(old["averageWER"] - new["averageWER"])
    if gain < MIN_ABSOLUTE_GAIN or gain < round3(MIN_RELATIVE_GAIN * old["averageWER"]):
        return None
    wins = sum(new["scores"][s] < old["scores"][s] for s in datasets)
    if wins < MIN_SET_WINS:
        return None
    if any(round3(new["scores"][s] - old["scores"][s]) > MAX_GUARD_REGRESSION for s in guard_sets):
        return None
    return gain, wins


def about_as_accurate(new: dict, old: dict, guard_sets: list[str]) -> bool:
    return (round3(new["averageWER"] - old["averageWER"]) <= MAX_ACCURACY_LOSS
            and all(round3(new["scores"][s] - old["scores"][s]) <= MAX_GUARD_REGRESSION for s in guard_sets))


def shared_times(new: dict, old: dict | None) -> tuple[float, float] | None:
    """Times of two engine files on one Mac that ran both."""
    for machine in sorted(new["speeds"]):
        if old and machine in old["speeds"]:
            return new["speeds"][machine], old["speeds"][machine]
    return None


def cost_win(new_bytes: int, old_bytes: int, times: tuple[float, float] | None) -> str | None:
    """The faster and smaller rules in RadarScorer.swift."""
    if (times and times[0] <= MAX_TIME_RATIO * times[1] and times[1] - times[0] >= MIN_TIME_SAVED_MS
            and new_bytes <= MAX_GROWTH_RATIO * old_bytes):
        return "faster"
    if new_bytes > MAX_SIZE_RATIO * old_bytes or old_bytes - new_bytes < MIN_BYTES_SAVED:
        return None
    return None if times and times[0] > MAX_SLOWDOWN_RATIO * times[1] else "smaller"


def missing_models(manifest: dict, catalog: dict) -> list[dict]:
    runnable = {m["leaderboardId"] for m in manifest["models"] if m["runtime"]}
    return [{
        "id": entry["id"],
        "displayName": entry["displayName"],
        "leaderboardId": entry["leaderboardId"],
        "matchingRows": sum(m["leaderboardId"] == entry["leaderboardId"] for m in manifest["models"]),
    } for entry in catalog["models"] if entry["leaderboardId"] not in runnable]


def baseline_model(manifest: dict, catalog: dict) -> dict | None:
    """The most accurate catalog model small enough for the app to suggest.

    None while a model that small is missing. It may be the best one, and
    comparing with a weaker model would report models that are no better.
    """
    sizes = {entry["id"]: entry["bytes"] for entry in catalog["models"]}
    if any(sizes[m["id"]] <= MAX_BYTES for m in missing_models(manifest, catalog)):
        return None
    small = [m for m in manifest["models"] if m["runtime"] and m["runtime"]["bytes"] <= MAX_BYTES]
    return min(small, key=lambda m: m["averageWER"], default=None)


def promising_models(manifest: dict, catalog: dict, baseline: dict, engine: dict | None = None) -> list[dict]:
    """Models worth adding. Without the engine's catalog only accuracy counts."""
    files = engine["models"] if engine else {}
    # Hugging Face ids ignore case, so a recased id is still the same model.
    seen = {engine_catalog.name_key(entry["leaderboardId"]) for entry in catalog["models"]}
    found = []
    for model in manifest["models"]:
        key = engine_catalog.name_key(model["leaderboardId"])
        if (key in seen or model["kind"] != "open"
                or (model["license"] or "").casefold() not in ALLOWED_LICENSES
                or model["parameters"] is None or model["parameters"] > MAX_PROMISING_PARAMETERS):
            continue
        win = accuracy_win(model, baseline, manifest["datasets"], manifest["guardSets"])
        made_from, file = engine_catalog.find_file(files, model["leaderboardId"]) or (None, None)
        reason = "more accurate" if win else None
        if reason is None and file and about_as_accurate(model, baseline, manifest["guardSets"]):
            _, old_file = engine_catalog.find_file(files, baseline["leaderboardId"]) or (None, None)
            times = shared_times(file, old_file)
            reason = cost_win(file["bytes"], baseline["runtime"]["bytes"], times)
        if reason is None:
            continue
        seen.add(key)  # several rows can share one repository
        found.append({
            **{k: model[k] for k in ("leaderboardId", "name", "averageWER", "license", "parameters")},
            "reason": reason,
            "gain": round3(baseline["averageWER"] - model["averageWER"]),
            "setWins": sum(model["scores"][s] < baseline["scores"][s] for s in manifest["datasets"]),
            "setCount": len(manifest["datasets"]),
            "engineFile": file and {
                **{k: file[k] for k in ("repo", "file", "bytes", "minEngine", "speeds")},
                "madeFrom": made_from if made_from != model["leaderboardId"].casefold() else None,
            },
        })
    return found


def add_entries(promising: list[dict], engine: dict | None, opener=engine_catalog.open_url) -> None:
    """Attach a ready-to-review catalog entry where the engine has a file."""
    for model in promising:
        model["entry"] = None
        if not model["engineFile"]:
            continue
        try:
            _, file = engine_catalog.find_file(engine["models"], model["leaderboardId"])
            model["entry"] = engine_catalog.catalog_entry(model["leaderboardId"], file, opener)
        except Exception as exc:  # the issue is still useful without it
            log.warning("no catalog entry for %s: %s", model["leaderboardId"], exc)


def build_report(manifest: dict, catalog: dict, checked_at: str, engine: dict | None = None,
                 opener=engine_catalog.open_url) -> dict:
    baseline = baseline_model(manifest, catalog)
    promising = promising_models(manifest, catalog, baseline, engine) if baseline else []
    add_entries(promising, engine, opener)
    return {
        "checkedAt": checked_at,
        "leaderboardVersion": manifest["source"]["leaderboardVersion"],
        "baseline": baseline and {
            "id": baseline["runtime"]["id"],
            "displayName": baseline["runtime"]["displayName"],
            "averageWER": baseline["averageWER"],
        },
        "missingCatalogModels": missing_models(manifest, catalog),
        "promisingModels": promising,
        "engineUpdate": {"current": engine["pinned"], "latest": engine["latest"]}
        if engine and engine["latest"] != engine["pinned"] else None,
    }
