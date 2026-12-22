"""Find what a person should look at after an import.

Lists catalog models that no longer match the leaderboard, and models that are
not in the catalog but look good enough to add. Standard library only.
"""

from __future__ import annotations

import math

# These mirror RadarPolicy in Sources/DictationCore/RadarScorer.swift.
# A test compares them with the Swift file.
MAX_BYTES = 1_073_741_824  # 1 GiB
ALLOWED_LICENSES = {"apache-2.0", "mit", "cc-by-4.0"}
MIN_ABSOLUTE_GAIN = 0.50
MIN_RELATIVE_GAIN = 0.08
MIN_SET_WINS = 6
MAX_GUARD_REGRESSION = 0.50

# Only for the report: bigger models are unlikely to run well on a laptop.
MAX_PROMISING_PARAMETERS = 3_000_000_000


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


def missing_models(manifest: dict, catalog: dict) -> list[dict]:
    runnable = {m["runtime"]["id"] for m in manifest["models"] if m["runtime"]}
    return [{
        "id": entry["id"],
        "displayName": entry["displayName"],
        "leaderboardId": entry["leaderboardId"],
        "matchingRows": sum(m["leaderboardId"] == entry["leaderboardId"] for m in manifest["models"]),
    } for entry in catalog["models"] if entry["id"] not in runnable]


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


def promising_models(manifest: dict, catalog: dict, baseline: dict) -> list[dict]:
    # Hugging Face ids ignore case, so a recased id is still the same model.
    seen = {entry["leaderboardId"].casefold() for entry in catalog["models"]}
    found = []
    for model in manifest["models"]:
        key = model["leaderboardId"].casefold()
        if (key in seen or model["kind"] != "open"
                or (model["license"] or "").casefold() not in ALLOWED_LICENSES
                or model["parameters"] is None or model["parameters"] > MAX_PROMISING_PARAMETERS):
            continue
        win = accuracy_win(model, baseline, manifest["datasets"], manifest["guardSets"])
        if win is None:
            continue
        seen.add(key)  # several rows can share one repository
        found.append({
            **{k: model[k] for k in ("leaderboardId", "name", "averageWER", "license", "parameters")},
            "gain": win[0],
            "setWins": win[1],
            "setCount": len(manifest["datasets"]),
        })
    return found


def build_report(manifest: dict, catalog: dict, checked_at: str) -> dict:
    baseline = baseline_model(manifest, catalog)
    return {
        "checkedAt": checked_at,
        "leaderboardVersion": manifest["source"]["leaderboardVersion"],
        "baseline": baseline and {
            "id": baseline["runtime"]["id"],
            "displayName": baseline["runtime"]["displayName"],
            "averageWER": baseline["averageWER"],
        },
        "missingCatalogModels": missing_models(manifest, catalog),
        "promisingModels": promising_models(manifest, catalog, baseline) if baseline else [],
    }
