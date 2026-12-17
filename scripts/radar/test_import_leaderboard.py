import copy
import datetime as dt
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import import_leaderboard as imp  # noqa: E402

HERE = Path(__file__).parent
ROOT = HERE.parents[1]
FIXTURE = json.loads((HERE / "fixtures/space-config.json").read_text())
CATALOG = json.loads((ROOT / "data/runtime-catalog.json").read_text())
NOW = dt.datetime(2026, 12, 16, tzinfo=dt.timezone.utc)


def table(config):
    for comp in config["components"]:
        value = comp.get("props", {}).get("value")
        if isinstance(value, dict) and "Voice Arena Monsoon" in value.get("headers", []) and "model" in value["headers"]:
            return value
    raise AssertionError("fixture table not found")


class BuildManifestTests(unittest.TestCase):
    def test_fixture_builds_expected_manifest(self):
        m = imp.build_manifest(FIXTURE, CATALOG, NOW)
        self.assertEqual(m["source"]["leaderboardVersion"], "1.19.1")
        self.assertEqual(m["source"]["rowsRead"], 85)
        self.assertEqual(m["guardSets"], ["urgent24", "monsoon"])
        by_id = {x["leaderboardId"]: x for x in m["models"]}
        nano = by_id["CohereLabs/cohere-transcribe-2.0-nano"]
        self.assertEqual(nano["averageWER"], 5.77)
        self.assertEqual(nano["scores"]["urgent24"], 9.82)
        self.assertEqual(nano["runtime"]["sha256"], CATALOG["models"][0]["sha256"])
        self.assertEqual(by_id["nvidia/parakeet-tdt-0.6b-v3"]["averageWER"], 7.04)
        self.assertIsNone(by_id["FermionResearch/Phonon-2.5-English"]["runtime"])
        self.assertEqual(sum(1 for x in m["models"] if x["runtime"]), len(CATALOG["models"]))

    def test_missing_column_fails(self):
        broken = copy.deepcopy(FIXTURE)
        t = table(broken)
        t["headers"] = [h if h != "URGENT24" else "URGENT25" for h in t["headers"]]
        with self.assertRaises(imp.ValidationError):
            imp.build_manifest(broken, CATALOG, NOW)

    def test_row_with_wrong_average_is_skipped(self):
        broken = copy.deepcopy(FIXTURE)
        t = table(broken)
        col = t["headers"].index("Average WER ⬇️")
        t["data"][0][col] = "1.00"
        m = imp.build_manifest(broken, CATALOG, NOW)
        self.assertEqual(m["source"]["rowsValid"], 84)

    def test_many_bad_rows_fail(self):
        broken = copy.deepcopy(FIXTURE)
        t = table(broken)
        col = t["headers"].index("AMI-Cleaned")
        for row in t["data"][:10]:
            row[col] = None
        with self.assertRaises(imp.ValidationError):
            imp.build_manifest(broken, CATALOG, NOW)

    def test_catalog_model_missing_from_board_fails(self):
        catalog = copy.deepcopy(CATALOG)
        catalog["models"][0]["leaderboardId"] = "nobody/not-on-the-board"
        with self.assertRaises(imp.ValidationError):
            imp.build_manifest(FIXTURE, catalog, NOW)


class MainTests(unittest.TestCase):
    def run_main(self, config, out):
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump(config, f)
        return imp.main(["--config-file", f.name, "--out", str(out), "--no-metadata"])

    def test_malformed_input_leaves_existing_file(self):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "v1.json"
            out.write_text('{"last": "good"}')
            self.assertEqual(self.run_main({"components": []}, out), 1)
            self.assertEqual(out.read_text(), '{"last": "good"}')

    def test_unchanged_board_does_not_rewrite(self):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "v1.json"
            self.assertEqual(self.run_main(FIXTURE, out), 0)
            first = out.read_text()
            self.assertEqual(self.run_main(FIXTURE, out), 0)
            self.assertEqual(out.read_text(), first)


if __name__ == "__main__":
    unittest.main()
