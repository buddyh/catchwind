#!/usr/bin/env python3
"""Open GitHub issues for the daily radar job, without duplicates.

  radar_issues.py report <path>   issues for a report from import_leaderboard.py
  radar_issues.py failure         issue saying that the job failed

Each issue body carries a hidden marker line. A new issue is opened only when
no earlier issue from this workflow has the same marker. Leaderboard text is
untrusted, so it reaches gh only as an argument and Markdown only as code.

Standard library only, and one file: the workflow runs it without a checkout.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
import os
import re
import subprocess
import sys
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

# Anyone can open an issue on a public repository, so only trust our markers.
BOT = "github-actions[bot]"
MAX_TEXT = 128
GH_TIMEOUT = 60  # seconds
GhRunner = Callable[[list[str]], str]

log = logging.getLogger("radar-issues")


@dataclass(frozen=True)
class Issue:
    key: str
    title: str
    text: str
    once: bool = False  # never open again, even after the first was closed

    @property
    def marker(self) -> str:
        # Hashed, so an untrusted id cannot end the HTML comment.
        digest = hashlib.sha256(self.key.encode("utf-8", "surrogatepass")).hexdigest()
        return f"<!-- catchwind-radar {digest} -->"

    @property
    def body(self) -> str:
        return f"{self.text}\n\n{self.marker}\n"


def printable(value: object) -> str:
    """One short line with no control, bidirectional or invisible characters."""
    text = "".join(c if c.isprintable() else " " for c in str(value))
    return " ".join(text.split())[:MAX_TEXT].strip()


def code(value: object) -> str:
    """A Markdown code span. GitHub makes no mentions, links or HTML inside one."""
    return f"`{printable(value).replace('`', '') or 'unknown'}`"


def title_text(value: object) -> str:
    """Titles have no safe code span, so keep only plain characters."""
    return re.sub(r"[^A-Za-z0-9._/ -]+", "-", printable(value)) or "unknown"


def how_to_add(model: dict) -> str:
    file = model.get("engineFile")
    if not file:
        return ("The engine has no ready-made file for it. To add it, it needs a GGUF file that the engine can run, "
                "and a reviewed entry in `data/runtime-catalog.json`.")
    lines = [f"The engine's makers publish a file for it: {code(file['file'])}, {code(file['bytes'])} bytes. "
             f"It needs engine {code(file['minEngine'])} or later."]
    if file.get("madeFrom"):
        lines.append(f"The file was made from {code(file['madeFrom'])}, which has a slightly different name. "
                     "Check that it is the same model.")
    if file["speeds"]:
        lines.append("Their times for an 11 second clip: "
                     + ", ".join(f"{code(name)} {code(ms)} ms" for name, ms in sorted(file["speeds"].items())) + ".")
    if model.get("entry"):
        # ASCII JSON has no backticks here: every value was checked against a strict pattern.
        lines.append("Entry to review for `data/runtime-catalog.json`:\n\n```json\n"
                     + json.dumps(model["entry"], indent=2).replace("`", "") + "\n```\n\n"
                     "Before adding it, check the license and hash, run "
                     "`scripts/measure-models.sh` and copy the time into `macSpeeds`.")
    return "\n\n".join(lines) + "\n\n"


def report_issues(report: dict) -> list[Issue]:
    issues = []
    for model in report["missingCatalogModels"]:
        issues.append(Issue(
            key=f"missing:{model['id']}",
            title=f"Radar: catalog model {title_text(model['id'])} does not match the leaderboard",
            text=f"The catalog model {code(model['id'])} matched {code(model['matchingRows'])} valid leaderboard "
                 "rows. It must match exactly one.\n\n"
                 f"- Expected leaderboard id: {code(model['leaderboardId'])}\n\n"
                 "The app cannot suggest this model until it matches again. "
                 "Check its `leaderboardId` in `data/runtime-catalog.json`.",
        ))
    baseline = report["baseline"]
    for model in report["promisingModels"]:
        issues.append(Issue(
            # Without "-hf", like name_key in engine_catalog.py: a model and its copy get one issue.
            key=f"promising:{model['leaderboardId'].casefold().removesuffix('-hf')}",
            title=f"Radar: consider adding {title_text(model['leaderboardId'])}",
            text=f"A model that is not in the catalog looks worth adding, because it is {code(model['reason'])}.\n\n"
                 f"- Model: {code(model['leaderboardId'])}\n"
                 f"- Name on the leaderboard: {code(model['name'])}\n"
                 f"- Average WER: {code(model['averageWER'])} ({code(format(-model['gain'], '+.2f'))} points against "
                 f"{code(baseline['id'])})\n"
                 f"- Better on {code(model['setWins'])} of {code(model['setCount'])} test sets\n"
                 f"- License: {code(model['license'])}\n"
                 f"- Parameters: {code(model['parameters'])}\n\n"
                 f"{how_to_add(model)} Close this issue if it is not a fit. "
                 "It will not be opened again.",
            once=True,
        ))
    if update := report.get("engineUpdate"):
        issues.append(Issue(
            key=f"engine:{update['latest']}",
            title=f"Radar: transcribe.cpp {title_text(update['latest'])} is available",
            text=f"The app uses transcribe.cpp {code(update['current'])}. A newer engine can run more models.\n\n"
                 "To update, change the version and checksum in `scripts/fetch-engine.sh`, the engine version in "
                 "`Sources/DictationCore/RadarScorer.swift` and `data/runtime-catalog.json`, and the vendored Swift "
                 "wrapper. Then run all tests.",
            once=True,
        ))
    return issues


def failure_issue(run_url: str) -> Issue:
    return Issue(
        key="failure",
        title="Radar: the daily refresh failed",
        text=f"The radar workflow failed. See the log of [the failed run]({run_url}).\n\n"
             "If the import failed, the app keeps using the last good manifest. While this issue is open, "
             "later failures do not open another one. Close it when the job works again.",
    )


def run_gh(args: list[str]) -> str:
    result = subprocess.run(["gh", *args], capture_output=True, encoding="utf-8", timeout=GH_TIMEOUT)
    if result.returncode != 0:
        raise RuntimeError(f"gh {args[0]} failed: {result.stderr.strip()}")
    return result.stdout


def existing_markers(repo: str, gh: GhRunner) -> dict[str, bool]:
    """Marker line -> is any issue with it still open? Reads every page, open and closed."""
    output = gh(["api", "--paginate", f"repos/{repo}/issues?state=all&per_page=100",
                 "--jq", ".[] | select(.pull_request == null) | {state, body, user: .user.login} | tojson"])
    markers: dict[str, bool] = {}
    for line in output.split("\n"):
        if not line.strip():
            continue
        issue = json.loads(line)
        if issue["user"] != BOT:
            continue
        for text in (issue["body"] or "").splitlines():
            if text.startswith("<!-- catchwind-radar "):
                marker = text.strip()
                markers[marker] = markers.get(marker, False) or issue["state"] == "open"
    return markers


def open_issues(issues: list[Issue], repo: str, gh: GhRunner) -> bool:
    """Open the issues that don't exist yet. False if any could not be opened."""
    if not issues:
        log.info("nothing to report")
        return True
    # If this fails, stop: opening issues without knowing the old ones makes duplicates.
    markers = existing_markers(repo, gh)
    ok = True
    for issue in issues:
        if issue.marker in markers and (issue.once or markers[issue.marker]):
            log.info("already reported: %s", issue.title)
            continue
        try:
            gh(["issue", "create", "--repo", repo, "--title", issue.title, "--body", issue.body])
        except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
            log.error("could not open %r: %s", issue.title, exc)
            ok = False
            continue
        markers[issue.marker] = True
        log.info("opened: %s", issue.title)
    return ok


def main(argv: list[str] | None = None, *, gh: GhRunner = run_gh) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("report").add_argument("path", type=Path)
    commands.add_parser("failure")
    args = parser.parse_args(argv)

    logging.basicConfig(level=logging.INFO, format="%(asctime)s | %(levelname)s | %(message)s")
    try:
        repo = os.environ["GITHUB_REPOSITORY"]
        if args.command == "failure":
            server, run_id = os.environ["GITHUB_SERVER_URL"], os.environ["GITHUB_RUN_ID"]
            issues = [failure_issue(f"{server}/{repo}/actions/runs/{run_id}")]
        else:
            issues = report_issues(json.loads(args.path.read_text(encoding="utf-8")))
        return 0 if open_issues(issues, repo, gh) else 1
    except (RuntimeError, KeyError, TypeError, ValueError, OSError, subprocess.SubprocessError) as exc:
        log.error("could not update issues: %s: %s", type(exc).__name__, exc)
        return 1


if __name__ == "__main__":
    sys.exit(main())
