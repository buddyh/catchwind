import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parent))
import radar_issues as ri  # noqa: E402

ENV = {"GITHUB_REPOSITORY": "owner/repo", "GITHUB_SERVER_URL": "https://github.com", "GITHUB_RUN_ID": "42"}
HOSTILE = "evil/`x` @admin #1 [a](https://evil.test) <img src=x>\n\n<!-- hi -->\u202e$(id); --repo other"


def promising(model_id="new/model", **changes):
    return {"leaderboardId": model_id, "name": model_id, "averageWER": 5.0, "license": "mit",
            "parameters": 10**9, "reason": "more accurate", "gain": 0.8, "setWins": 9, "setCount": 9, **changes}


def missing(model_id="small"):
    return {"id": model_id, "displayName": "Small", "leaderboardId": "org/" + model_id, "matchingRows": 0}


def report(promising_models=(), missing_models=()):
    return {"baseline": {"id": "base", "displayName": "Base", "averageWER": 5.8},
            "promisingModels": list(promising_models), "missingCatalogModels": list(missing_models)}


class FakeGh:
    """Keeps issues in memory and answers the two gh calls the script makes."""

    def __init__(self):
        self.issues = []
        self.calls = []
        self.fail_titles = ()
        self.fail_list = False

    def __call__(self, args):
        self.calls.append(args)
        if args[0] == "api":
            if self.fail_list:
                raise RuntimeError("gh api failed: HTTP 502")
            return "".join(json.dumps({k: i[k] for k in ("state", "body", "user")}) + "\n" for i in self.issues)
        assert args[:5] == ["issue", "create", "--repo", "owner/repo", "--title"], args
        title, body = args[5], args[7]
        if any(t in title for t in self.fail_titles):
            raise RuntimeError("gh issue failed: HTTP 500")
        self.issues.append({"title": title, "body": body, "state": "open", "user": ri.BOT})
        return "https://github.com/owner/repo/issues/1\n"

    @property
    def titles(self):
        return [i["title"] for i in self.issues]


class IssueTests(unittest.TestCase):
    def setUp(self):
        self.gh = FakeGh()

    def run_report(self, *args, **kwargs):
        with tempfile.TemporaryDirectory() as d, patch.dict(os.environ, ENV):
            path = Path(d) / "report.json"
            path.write_text(json.dumps(report(*args, **kwargs)))
            return ri.main(["report", str(path)], gh=self.gh)

    def run_failure(self):
        with patch.dict(os.environ, ENV):
            return ri.main(["failure"], gh=self.gh)

    def test_empty_report_makes_no_calls(self):
        self.assertEqual(self.run_report(), 0)
        self.assertEqual(self.gh.calls, [])

    def test_promising_model_is_reported_once_even_after_closing(self):
        self.assertEqual(self.run_report([promising()]), 0)
        self.assertEqual(self.gh.titles, ["Radar: consider adding new/model"])
        self.run_report([promising(averageWER=4.0)])
        self.gh.issues[0]["state"] = "closed"
        self.run_report([promising("New/Model")])
        self.assertEqual(len(self.gh.issues), 1)
        self.run_report([promising(), promising("new/other")])
        self.assertEqual(len(self.gh.issues), 2)

    def test_a_model_and_its_hf_copy_share_one_issue(self):
        keys = [ri.report_issues(report([promising(name)]))[0].key for name in ("new/model", "New/Model-hf", "new/model-pro")]
        self.assertEqual(keys[0], keys[1])
        self.assertNotEqual(keys[0], keys[2])

    def test_missing_model_has_one_open_issue(self):
        self.run_report([], [missing(), missing("other")])
        self.run_report([], [missing(), missing("other")])
        self.assertEqual(len(self.gh.issues), 2)
        self.gh.issues[0]["state"] = "closed"
        self.run_report([], [missing(), missing("other")])
        self.run_report([], [missing(), missing("other")])
        self.assertEqual(len(self.gh.issues), 3)

    def test_failure_has_one_open_issue(self):
        self.assertEqual(self.run_failure(), 0)
        self.assertEqual(self.run_failure(), 0)
        self.assertEqual(len(self.gh.issues), 1)
        self.assertIn("https://github.com/owner/repo/actions/runs/42", self.gh.issues[0]["body"])
        self.gh.issues[0]["state"] = "closed"
        self.run_failure()
        self.assertEqual(len(self.gh.issues), 2)

    def test_markers_survive_crlf_and_added_text(self):
        self.run_failure()
        self.gh.issues[0]["body"] = self.gh.issues[0]["body"].replace("\n", "\r\n") + "\r\nLooking at it."
        self.run_failure()
        self.assertEqual(len(self.gh.issues), 1)

    def test_issues_from_other_people_are_ignored(self):
        self.gh.issues.append({"title": "x", "body": ri.failure_issue("u").body, "state": "open", "user": "mallory"})
        self.gh.issues.append({"title": "x", "body": None, "state": "open", "user": ri.BOT})
        self.run_failure()
        self.assertEqual(len(self.gh.issues), 3)

    def test_failed_listing_opens_nothing(self):
        self.gh.fail_list = True
        with self.assertLogs("radar-issues", level="ERROR"):
            self.assertEqual(self.run_report([promising()]), 1)
        self.assertEqual(self.gh.issues, [])

    def test_one_failed_issue_does_not_stop_the_others(self):
        self.gh.fail_titles = ("new/a",)
        with self.assertLogs("radar-issues", level="ERROR"):
            self.assertEqual(self.run_report([promising("new/a"), promising("new/b")]), 1)
        self.assertEqual(self.gh.titles, ["Radar: consider adding new/b"])

    def test_unreadable_report_fails_cleanly(self):
        with patch.dict(os.environ, ENV), self.assertLogs("radar-issues", level="ERROR"):
            self.assertEqual(ri.main(["report", "/nonexistent/report.json"], gh=self.gh), 1)

    def test_hostile_names_are_inert(self):
        self.run_report([promising(HOSTILE, license=HOSTILE)], [missing(HOSTILE)])
        for issue in self.gh.issues:
            self.assertRegex(issue["title"], r"\A[A-Za-z0-9._/: -]+\Z")
            lines = issue["body"].splitlines()
            self.assertEqual(sum(line.startswith("<!--") for line in lines), 1)
            # Nothing outside the code spans comes from the leaderboard.
            outside = [part for line in lines[:-1] for part in line.split("`")[::2]]
            for text in ("evil", "admin", "#1", "<", "](", "$("):
                self.assertNotIn(text, "".join(outside))
            self.assertTrue(all(line.count("`") % 2 == 0 for line in lines))
            self.assertNotIn("\u202e", issue["body"])

    def test_name_cannot_forge_a_marker(self):
        self.run_report([promising("a/b", name=ri.failure_issue("u").marker)])
        self.run_failure()
        self.assertEqual(len(self.gh.issues), 2)

    def test_text_helpers(self):
        self.assertEqual(ri.code("``"), "`unknown`")
        self.assertEqual(ri.code(None), "`None`")
        self.assertEqual(ri.code("x" * 500), "`" + "x" * ri.MAX_TEXT + "`")
        self.assertEqual(ri.title_text("\ud800\n"), "unknown")

    def test_gh_runs_without_a_shell(self):
        done = subprocess.CompletedProcess([], 0, stdout="ok", stderr="")
        with patch.object(ri.subprocess, "run", return_value=done) as run:
            self.assertEqual(ri.run_gh(["issue", "create", "--title", "$(id)"]), "ok")
        self.assertEqual(run.call_args.args[0], ["gh", "issue", "create", "--title", "$(id)"])
        self.assertFalse(run.call_args.kwargs.get("shell"))
        done.returncode = 1
        with patch.object(ri.subprocess, "run", return_value=done), self.assertRaises(RuntimeError):
            ri.run_gh(["api"])


if __name__ == "__main__":
    unittest.main()
