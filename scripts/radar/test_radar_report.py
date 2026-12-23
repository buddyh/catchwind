import json
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).parent))
import import_leaderboard as imp  # noqa: E402
import radar_report as rep  # noqa: E402

HERE = Path(__file__).parent
CATALOG_FILE = HERE / "fixtures/runtime-catalog.json"
ROOT = Path(__file__).resolve().parents[2]
SETS = ["a", "b", "c", "d", "e", "f", "g", "guard1", "guard2"]
GIB = 1_073_741_824


def model(name, wer, *, runtime=None, **changes):
    return {"leaderboardId": name, "name": name, "averageWER": wer, "scores": dict.fromkeys(SETS, wer),
            "kind": "open", "license": "apache-2.0", "parameters": 600_000_000, "runtime": runtime, **changes}


def runtime(model_id, size=GIB):
    return {"id": model_id, "displayName": model_id.title(), "leaderboardId": "org/" + model_id, "bytes": size}


CATALOG = {"models": [runtime("small"), runtime("worse"), runtime("large", GIB + 1)]}
BOARD = [
    model("org/large", 4.0, runtime=CATALOG["models"][2]),
    model("org/small", 6.0, runtime=CATALOG["models"][0]),
    model("org/worse", 8.0, runtime=CATALOG["models"][1]),
]


def report(*models, catalog=CATALOG, board=BOARD):
    manifest = {"source": {"leaderboardVersion": "1.0.0"}, "datasets": SETS,
                "guardSets": ["guard1", "guard2"], "models": [*models, *board]}
    return rep.build_report(manifest, catalog, "2026-12-16T00:00:00Z")


def promising(*models):
    return [m["leaderboardId"] for m in report(*models)["promisingModels"]]


class ReportTests(unittest.TestCase):
    def test_policy_matches_the_swift_scorer(self):
        swift = (ROOT / "Sources/DictationCore/RadarScorer.swift").read_text()

        def value(name):
            return float(re.search(rf"var {name}(?:: \w+)? = ([\d._]+)", swift).group(1).replace("_", ""))

        # The report uses the app's standard size limit, which is one GiB.
        limits = (ROOT / "Sources/DictationCore/RadarSizeLimit.swift").read_text()
        self.assertIn("var maxBytes = RadarSizeLimit.standard.maxBytes", swift)
        self.assertIn("static let standard = RadarSizeLimit.oneGB", limits)
        self.assertIn("case .oneGB: gib\n", limits)
        gib = re.search(r"let gib: Int64 = ([\d_]+)", limits).group(1)
        self.assertEqual(int(gib), rep.MAX_BYTES)
        self.assertEqual(value("minAbsoluteGain"), rep.MIN_ABSOLUTE_GAIN)
        self.assertEqual(value("minRelativeGain"), rep.MIN_RELATIVE_GAIN)
        self.assertEqual(value("minSetWins"), rep.MIN_SET_WINS)
        self.assertEqual(value("maxGuardRegression"), rep.MAX_GUARD_REGRESSION)
        self.assertEqual(value("maxAccuracyLoss"), rep.MAX_ACCURACY_LOSS)
        self.assertEqual(value("maxTimeRatio"), rep.MAX_TIME_RATIO)
        self.assertEqual(value("minTimeSavedMs"), rep.MIN_TIME_SAVED_MS)
        self.assertEqual(value("maxGrowthRatio"), rep.MAX_GROWTH_RATIO)
        self.assertEqual(value("maxSizeRatio"), rep.MAX_SIZE_RATIO)
        self.assertEqual(value("minBytesSaved"), rep.MIN_BYTES_SAVED)
        self.assertEqual(value("maxSlowdownRatio"), rep.MAX_SLOWDOWN_RATIO)
        licenses = re.search(r"allowedLicenses: Set<String> = \[(.*?)\]", swift).group(1)
        self.assertEqual({x.lower() for x in re.findall(r'"([^"]+)"', licenses)}, rep.ALLOWED_LICENSES)

    def test_compares_with_the_best_model_up_to_one_gib(self):
        result = report(model("new/model", 5.0))
        self.assertEqual(result["baseline"], {"id": "small", "displayName": "Small", "averageWER": 6.0})
        self.assertEqual(result["promisingModels"], [{
            "leaderboardId": "new/model", "name": "new/model", "averageWER": 5.0, "license": "apache-2.0",
            "parameters": 600_000_000, "reason": "more accurate", "gain": 1.0, "setWins": 9, "setCount": 9,
            "engineFile": None, "entry": None}])
        self.assertIsNone(result["engineUpdate"])
        self.assertEqual(result["missingCatalogModels"], [])

    def test_no_baseline_means_no_promising_models(self):
        result = report(model("new/model", 1.0), board=BOARD[:1])
        self.assertIsNone(result["baseline"])
        self.assertEqual(result["promisingModels"], [])

    def test_missing_small_model_means_no_promising_models(self):
        # Without org/small the next best is 8.0, which 7.0 would beat.
        result = report(model("new/model", 7.0), board=[BOARD[0], BOARD[2]])
        self.assertEqual([m["id"] for m in result["missingCatalogModels"]], ["small"])
        self.assertIsNone(result["baseline"])
        self.assertEqual(result["promisingModels"], [])

    def test_missing_large_model_keeps_the_baseline(self):
        result = report(model("new/model", 5.0), board=BOARD[1:])
        self.assertEqual(result["baseline"]["id"], "small")
        self.assertEqual(len(result["promisingModels"]), 1)

    def test_eligibility(self):
        for name, changes, expected in [
            ("mixed case license", {"license": "CC-By-4.0"}, True),
            ("mit", {"license": "MIT"}, True),
            ("other license", {"license": "cc-by-nc-4.0"}, False),
            ("no license", {"license": None}, False),
            ("three billion", {"parameters": 3_000_000_000}, True),
            ("over three billion", {"parameters": 3_000_000_001}, False),
            ("unknown size", {"parameters": None}, False),
            ("cloud service", {"kind": "api"}, False),
            ("catalog model in another case", {"leaderboardId": "ORG/Small"}, False),
        ]:
            with self.subTest(name):
                self.assertEqual(len(promising(model("new/model", 5.0, **changes))), int(expected))

    def test_accuracy_rule_edges(self):
        def scores(**changes):
            return {**dict.fromkeys(SETS, 5.0), **changes}

        worse = 6.5
        for name, wer, values, expected in [
            ("gain of exactly 0.50", 5.5, scores(), True),
            ("gain below 0.50", 5.51, scores(), False),
            ("six wins", 5.0, scores(a=worse, b=worse, c=worse), True),
            ("a tie is not a win", 5.0, scores(a=6.0, b=6.0, c=6.0, d=6.0), False),
            ("guard set worse by 0.50", 5.0, scores(guard1=6.5), True),
            ("guard set worse by more", 5.0, scores(guard2=6.51), False),
            ("other set much worse", 5.0, scores(a=20.0), True),
        ]:
            with self.subTest(name):
                self.assertEqual(len(promising(model("new/model", wer, scores=values))), int(expected))

    def test_relative_gain_and_float_rounding(self):
        def win(new, old):
            return rep.accuracy_win(model("n", new), model("o", old), SETS, [])

        self.assertEqual(win(6.54, 7.04), None)  # 0.50 is under 8 percent of 7.04
        self.assertEqual(win(9.2, 10.0), (0.8, 9))
        self.assertIsNone(win(9.21, 10.0))
        self.assertEqual(win(5.55, 6.05), (0.5, 9))

    def test_repository_with_several_rows_is_listed_once(self):
        self.assertEqual(promising(model("new/model", 4.5), model("New/Model", 5.0)), ["new/model"])

    def test_missing_models_count_their_rows(self):
        self.assertEqual(report(board=BOARD[1:])["missingCatalogModels"], [
            {"id": "large", "displayName": "Large", "leaderboardId": "org/large", "matchingRows": 0}])
        twice = [model("org/large", 4.0), model("org/large", 4.0)]
        result = report(*twice, board=BOARD[1:])
        self.assertEqual(result["missingCatalogModels"][0]["matchingRows"], 2)
        self.assertEqual(result["promisingModels"], [])


def offline(version):
    raise OSError("no network in tests")


def engine(**files):
    """An engine catalog with a file for each repository, org/<name>."""
    base = {"id": "m", "displayName": "M", "license": "mit", "languages": ["en"], "quant": "Q8_0",
            "repo": "handy-computer/m-gguf", "file": "m-Q8_0.gguf", "minEngine": "0.6.0"}
    return {"pinned": "0.6.0", "latest": "0.6.0",
            "models": {f"org/{name}": {**base, "bytes": size, "speeds": speeds}
                       for name, (size, speeds) in files.items()}}


class FasterAndSmallerTests(unittest.TestCase):
    def reasons(self, wer, files, **changes):
        manifest = {"source": {"leaderboardVersion": "1"}, "datasets": SETS, "guardSets": ["guard1", "guard2"],
                    "models": [model("org/new", wer, **changes), *BOARD]}
        return [m["reason"] for m in rep.promising_models(manifest, CATALOG, rep.baseline_model(manifest, CATALOG), files)]

    def test_rules(self):
        slow, quick = {"Apple M4": 300.0}, {"Apple M4": 150.0}
        for name, wer, files, expected in [
            ("half the size", 6.1, engine(new=(GIB // 2, {})), ["smaller"]),
            ("half the size, too many mistakes", 6.16, engine(new=(GIB // 2, {})), []),
            ("a little smaller", 6.0, engine(new=(GIB * 8 // 10, {})), []),
            ("half the time", 6.0, engine(new=(GIB, quick), small=(GIB, slow)), ["faster"]),
            ("half the time of an -hf copy", 6.0, engine(new=(GIB, quick), **{"small-hf": (GIB, slow)}), ["faster"]),
            ("half the time, much larger", 6.0, engine(new=(GIB * 2, quick), small=(GIB, slow)), []),
            ("half the time on another Mac", 6.0, engine(new=(GIB, quick), small=(GIB, {"Apple M1": 300.0})), []),
            ("saves too little time", 6.0, engine(new=(GIB, {"Apple M4": 10.0}), small=(GIB, {"Apple M4": 90.0})), []),
            ("small but slow", 6.0, engine(new=(GIB // 2, slow), small=(GIB, quick)), []),
            ("no file", 6.0, engine(), []),
            ("no engine catalog", 6.0, None, []),
            ("accuracy comes first", 5.0, engine(new=(GIB // 2, {})), ["more accurate"]),
        ]:
            with self.subTest(name):
                self.assertEqual(self.reasons(wer, files), expected)

    def test_an_hf_copy_uses_the_file_of_the_original(self):
        half = GIB // 2, {}
        for name, row, files, made_from in [
            ("same name", "Org/New", engine(new=half), None),
            ("copy on the leaderboard", "Org/New-hf", engine(new=half), "org/new"),
            ("copy in the engine", "org/new", engine(**{"new-hf": half}), "org/new-hf"),
            ("exact name first", "org/new-HF", engine(**{"new": (GIB, {}), "new-hf": half}), None),
        ]:
            with self.subTest(name):
                manifest = {"datasets": SETS, "guardSets": ["guard1", "guard2"], "models": [model(row, 6.0), *BOARD]}
                found = rep.promising_models(manifest, CATALOG, BOARD[1], files)
                self.assertEqual([(m["leaderboardId"], m["reason"]) for m in found], [(row, "smaller")])
                self.assertEqual(found[0]["engineFile"]["madeFrom"], made_from)
                self.assertEqual(found[0]["engineFile"]["bytes"], GIB // 2)

    def test_similar_names_are_not_the_same_model(self):
        for row in ("other/new", "org/new-hf-v2", "org/newhf", "org/new-pro", "org/new-hf-hf"):
            with self.subTest(row):
                self.assertEqual(self.reasons(6.0, engine(new=(GIB // 2, {})), leaderboardId=row), [])

    def test_an_hf_copy_gets_an_entry(self):
        found = [{"leaderboardId": "Org/New-hf", "engineFile": {"madeFrom": "org/new"}}]
        with patch.object(rep.engine_catalog, "catalog_entry", lambda repo, file, opener: (repo, file["bytes"])):
            rep.add_entries(found, engine(new=(5, {})))
        self.assertEqual(found[0]["entry"], ("Org/New-hf", 5))

    def test_a_copy_of_a_listed_model_is_not_listed_again(self):
        self.assertEqual(promising(model("org/small-hf", 4.5)), [])
        self.assertEqual(promising(model("new/model-hf", 4.5), model("new/model", 4.6)), ["new/model-hf"])

    def test_a_second_file_of_one_model_is_not_missing(self):
        both = {"models": [*CATALOG["models"], {**runtime("small-q4", 5), "leaderboardId": "org/small"}]}
        self.assertEqual(report(catalog=both)["missingCatalogModels"], [])
        self.assertEqual(report(catalog=both)["baseline"]["id"], "small")


class ImporterReportTests(unittest.TestCase):
    def test_report_is_written_even_when_the_manifest_is_unchanged(self):
        with tempfile.TemporaryDirectory() as d:
            out, report = Path(d) / "v1.json", Path(d) / "report.json"
            args = ["--catalog", str(CATALOG_FILE), "--config-file", str(HERE / "fixtures/space-config.json"), "--out", str(out),
                    "--report", str(report)]
            fetch = Mock(return_value={"cardData": {"license": "MIT"}, "safetensors": {"total": 10**9}})
            self.assertEqual(imp.main(args, fetcher=fetch, engine_loader=offline), 0)
            published, first = out.read_bytes(), json.loads(report.read_text())
            self.assertEqual(first["baseline"]["id"], "cohere-transcribe-2.0-nano")
            self.assertEqual(first["missingCatalogModels"], [])
            self.assertTrue(first["promisingModels"])
            report.unlink()
            self.assertEqual(imp.main(args, fetcher=fetch, engine_loader=offline), 0)
            self.assertEqual(out.read_bytes(), published)
            self.assertEqual(json.loads(report.read_text())["promisingModels"], first["promisingModels"])

    def test_report_failure_keeps_the_new_manifest(self):
        with tempfile.TemporaryDirectory() as d:
            out, taken = Path(d) / "v1.json", Path(d) / "taken"
            taken.mkdir()
            args = ["--catalog", str(CATALOG_FILE), "--config-file", str(HERE / "fixtures/space-config.json"), "--out", str(out),
                    "--report", str(taken), "--no-metadata"]
            self.assertEqual(imp.main(args), 1)
            self.assertEqual(len(json.loads(out.read_text())["models"]), 85)


if __name__ == "__main__":
    unittest.main()
