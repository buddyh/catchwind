import copy
import datetime as dt
import json
import sys
import tempfile
import unittest
from io import BytesIO
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.error import HTTPError

sys.path.insert(0, str(Path(__file__).parent))
import import_leaderboard as imp  # noqa: E402

HERE = Path(__file__).parent
FIXTURE = json.loads((HERE / "fixtures/space-config.json").read_text())
# A saved copy that goes with the saved leaderboard. These tests run before the
# daily import, so adding a model to the real catalog must not break them.
CATALOG_FILE = HERE / "fixtures/runtime-catalog.json"
CATALOG = json.loads(CATALOG_FILE.read_text())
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

    def test_out_of_range_rank_is_dropped(self):
        for bad in (1e25, 0, -3, 2.5, "x"):
            config = copy.deepcopy(FIXTURE)
            t = table(config)
            t["data"][0][t["headers"].index("Rank")] = bad
            models = imp.build_manifest(config, CATALOG, NOW)["models"]
            self.assertTrue(all(m["rank"] is None or 1 <= m["rank"] <= imp.MAX_RANK for m in models), bad)

    def test_tied_scores_keep_board_order(self):
        models = imp.build_manifest(FIXTURE, CATALOG, NOW)["models"]
        for a, b in zip(models, models[1:]):
            if a["averageWER"] == b["averageWER"] and a["rank"] and b["rank"]:
                self.assertLess(a["rank"], b["rank"])

    def test_link_text_names_models_that_share_a_link(self):
        m = imp.build_manifest(FIXTURE, CATALOG, NOW)
        by_id = {x["leaderboardId"]: x for x in m["models"]}
        self.assertEqual(by_id["https://yoob.com/speech-to-text/"]["name"], "yoob/yoob-asr-pro-v1")
        self.assertEqual(by_id["nvidia/parakeet-tdt-0.6b-v3"]["name"], "nvidia/parakeet-tdt-0.6b-v3")
        self.assertIsNone(imp.model_name_from_cell("no link"))
        self.assertEqual(imp.model_name_from_cell('<a href="x">a &amp; b</a>'), "a & b")
        shared = {}
        for x in m["models"]:
            shared.setdefault(x["leaderboardId"], set()).add(x["name"])
        for names in shared.values():
            self.assertNotIn(None, names)

    def test_source_rank_survives_rank_delta_and_sorting(self):
        config = copy.deepcopy(FIXTURE)
        t = table(config)
        t["data"][0][t["headers"].index("Rank")] = 12
        t["data"][0][t["headers"].index("Rank Δ")] = "+3"
        models = imp.build_manifest(config, CATALOG, NOW)["models"]
        self.assertEqual(models[0]["rank"], 12)
        self.assertCountEqual([m["rank"] for m in models], [r[0] for r in t["data"]])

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

    def test_wer_bounds_are_inclusive(self):
        t = table(copy.deepcopy(FIXTURE))
        for row, value in zip(t["data"], (0, 100)):
            for name in ("Average WER ⬇️", *imp.DATASETS):
                row[t["headers"].index(name)] = value
        rows = imp.parse_rows(t["headers"], t["data"])
        self.assertEqual([row["averageWER"] for row in rows[:2]], [0, 100])

    def test_invalid_wer_counts_toward_bad_row_budget(self):
        for column in ("Average WER ⬇️", "AMI-Cleaned"):
            with self.subTest(column=column), self.assertLogs("radar", level="WARNING"):
                t = table(copy.deepcopy(FIXTURE))
                index = t["headers"].index(column)
                for row, value in zip(t["data"], ("NaN", "inf", "-inf", -0.01, 100.01)):
                    row[index] = value
                with self.assertRaisesRegex(imp.ValidationError, "5 of 85"):
                    imp.parse_rows(t["headers"], t["data"])
        self.assertIsNone(imp.to_float(10**500))
        self.assertIsNone(imp.to_float("inf"))

    def test_many_bad_rows_fail(self):
        broken = copy.deepcopy(FIXTURE)
        t = table(broken)
        col = t["headers"].index("AMI-Cleaned")
        for row in t["data"][:10]:
            row[col] = None
        with self.assertRaises(imp.ValidationError):
            imp.build_manifest(broken, CATALOG, NOW)

    def test_package_includes_pinned_files_without_changing_gguf_rows(self):
        catalog = copy.deepcopy(CATALOG)
        package = {**catalog["models"][0], "id": "phonon-2.5-english",
                   "leaderboardId": "FermionResearch/Phonon-2.5-English",
                   "file": "phonon-2.5-english.phonon", "minEngine": "1.0.0",
                   "minimumMemoryGiB": 16,
                   "assets": [{"path": "decoder.bin", "bytes": 3, "sha256": "a" * 64,
                               "url": "https://example.invalid/decoder.bin"}]}
        catalog["models"].append(package)
        manifest = imp.build_manifest(FIXTURE, catalog, NOW)
        runtime = {m["runtime"]["id"]: m["runtime"] for m in manifest["models"] if m["runtime"]}
        self.assertEqual(runtime[package["id"]]["assets"], package["assets"])
        self.assertEqual(runtime[package["id"]]["minimumMemoryGiB"], 16)
        self.assertNotIn("assets", runtime[catalog["models"][0]["id"]])

    def test_catalog_model_missing_from_board_is_left_out(self):
        catalog = copy.deepcopy(CATALOG)
        catalog["models"][0]["leaderboardId"] = "nobody/not-on-the-board"
        with self.assertLogs("radar", level="WARNING") as logs:
            models = imp.build_manifest(FIXTURE, catalog, NOW)["models"]
        self.assertIn("cohere-transcribe-2.0-nano matched 0", " ".join(logs.output))
        self.assertEqual(len(models), 85)
        self.assertCountEqual([m["runtime"]["id"] for m in models if m["runtime"]],
                              [e["id"] for e in catalog["models"][1:]])

    def test_catalog_model_with_several_rows_has_no_runtime(self):
        config = copy.deepcopy(FIXTURE)
        t = table(config)
        target = CATALOG["models"][0]["leaderboardId"]
        cell = t["headers"].index("model")
        t["data"].append(next(r for r in t["data"] if f"huggingface.co/{target}\"" in r[cell]))
        with self.assertLogs("radar", level="WARNING") as logs:
            models = imp.build_manifest(config, CATALOG, NOW)["models"]
        self.assertIn("cohere-transcribe-2.0-nano matched 2", " ".join(logs.output))
        self.assertEqual([m["runtime"] for m in models if m["leaderboardId"] == target], [None, None])

    def test_no_catalog_model_on_board_fails(self):
        catalog = copy.deepcopy(CATALOG)
        for entry in catalog["models"]:
            entry["leaderboardId"] = "nobody/" + entry["id"]
        with self.assertLogs("radar", level="WARNING"), \
                self.assertRaisesRegex(imp.ValidationError, "no catalog model"):
            imp.build_manifest(FIXTURE, catalog, NOW)


class MetadataTests(unittest.TestCase):
    def test_open_weights_badge_overrides_url_without_hub_lookup(self):
        fetch = Mock(return_value={})
        models = imp.build_manifest(FIXTURE, CATALOG, NOW, fetcher=fetch)["models"]
        open_urls = [m for m in models if "://" in m["leaderboardId"] and m["kind"] == "open"]
        self.assertCountEqual([m["rank"] for m in open_urls], [47, 50, 66, 79])
        self.assertTrue(all("github.com" in m["leaderboardId"] for m in open_urls))
        self.assertFalse(any("://" in call.args[0] for call in fetch.call_args_list))
        self.assertEqual(imp.model_kind(open_urls[0]["leaderboardId"], "no badge"), "api")

    def test_only_fetches_distinct_repositories(self):
        models = [{"leaderboardId": name} for name in ("org/model", "https://otter.ai/", "org/model")]
        fetch = Mock(return_value={
            "createdAt": "2025-08-04T14:12:00.000Z",
            "cardData": {"license": "CC-BY-4.0"},
            "tags": ["license:other"],
            "safetensors": {"total": 33_697_781_029},
            "downloads": 123,
            "siblings": [{"rfilename": "model.safetensors", "size": 4_100}],
        })
        imp.enrich_models(models, fetch)
        fetch.assert_called_once_with("org/model", 10)
        self.assertEqual(models[0], {
            "leaderboardId": "org/model", "kind": "open", "released": "2025-08-04",
            "license": "cc-by-4.0", "parameters": 33_697_781_029, "weightsBytes": 4_100,
        })
        self.assertEqual(models[2], models[0])
        self.assertEqual(models[1], {
            "leaderboardId": "https://otter.ai/", "kind": "api", "released": None,
            "license": None, "parameters": None, "weightsBytes": None,
        })

    def test_tag_fallback_without_safetensors(self):
        result = imp.model_metadata({"cardData": None, "tags": ["asr", "license:MIT"]})
        self.assertEqual(result, {"released": None, "license": "mit", "parameters": None, "weightsBytes": None})

    def test_lookup_errors_leave_only_affected_rows_empty(self):
        # An explicit response body also initializes the file wrapper on Python 3.9.
        missing = HTTPError("nvidia/parakeet-tdt-0.6b-v3", 404, "Not Found", None, BytesIO())

        def fetch(model_id, timeout):
            if model_id == missing.url:
                raise missing
            if model_id == "openai/whisper-large-v3":
                raise TimeoutError("timed out")
            return {"cardData": {"license": "Apache-2.0"}}

        with self.assertLogs("radar", level="WARNING") as logs:
            manifest = imp.build_manifest(FIXTURE, CATALOG, NOW, fetcher=fetch)
        self.assertTrue(missing.closed)
        self.assertEqual(len(manifest["models"]), 85)
        by_id = {m["leaderboardId"]: m for m in manifest["models"]}
        for name in ("nvidia/parakeet-tdt-0.6b-v3", "openai/whisper-large-v3"):
            self.assertIn(name, "\n".join(logs.output))
            self.assertEqual(by_id[name]["kind"], "open")
            for field in ("released", "license", "parameters", "weightsBytes"):
                self.assertIsNone(by_id[name][field])
        self.assertEqual(by_id["CohereLabs/cohere-transcribe-2.0-nano"]["license"], "apache-2.0")

    def test_failed_lookup_only_reuses_safe_metadata_by_repository(self):
        models = [{"leaderboardId": "org/new"}, {"leaderboardId": "org/known", "rank": 2}]
        previous = {"models": [{"leaderboardId": "org/known", "rank": 1,
                                "license": "bad\ud800", "parameters": 42, "weightsBytes": 84, "released": "2025-12-01"}]}
        with self.assertLogs("radar", level="WARNING"):
            imp.enrich_models(models, Mock(side_effect=TimeoutError), previous)
        self.assertIsNone(models[0]["parameters"])
        self.assertEqual(models[1], {"leaderboardId": "org/known", "rank": 2, "kind": "open",
                                     "license": None, "parameters": 42, "weightsBytes": 84, "released": "2025-12-01"})

    def test_weights_size_counts_one_copy_of_the_model(self):
        def size(*files):
            return imp.weights_bytes([{"rfilename": name, "size": n} for name, n in files])

        self.assertEqual(size(("model.safetensors", 40), ("m.nemo", 41), ("pytorch_model.bin", 42),
                              ("mlx/model.safetensors", 43), ("README.md", 1)), 40)
        self.assertEqual(size(("model-00001-of-00002.safetensors", 30), ("model-00002-of-00002.safetensors", 12),
                              ("consolidated.safetensors", 42)), 42)
        self.assertEqual(size(("m.nemo", 41)), 41)
        whole, first, second = ("model.safetensors", 10), ("model-00001-of-00002.safetensors", 5), ("model-00002-of-00002.safetensors", 5)
        self.assertEqual(size(whole, first, second), 10)
        self.assertIsNone(size(first))
        self.assertIsNone(size(first, second, ("model-00001-of-00003.safetensors", 4)))

    def test_unclear_weights_size_is_left_out(self):
        self.assertIsNone(imp.weights_bytes(None))
        self.assertIsNone(imp.weights_bytes(["model.safetensors", {"rfilename": 3}]))
        self.assertIsNone(imp.weights_bytes([{"rfilename": "a.nemo", "size": 1}, {"rfilename": "b.nemo", "size": 1}]))
        self.assertIsNone(imp.weights_bytes([{"rfilename": "encoder.onnx", "size": 9}]))
        for bad in (None, True, 0, -1, "12"):
            self.assertIsNone(imp.weights_bytes([{"rfilename": "model.safetensors", "size": bad}]))
        with self.assertLogs("radar", level="WARNING"):
            result = imp.model_metadata({"siblings": [{"rfilename": "model.safetensors", "size": 2**63}]})
        self.assertIsNone(result["weightsBytes"])

    def test_exhausted_budget_skips_requests(self):
        fetch = Mock()
        with patch.object(imp, "METADATA_BUDGET", 0), self.assertLogs("radar", level="WARNING"):
            imp.enrich_models([{"leaderboardId": "org/model"}], fetch)
        fetch.assert_not_called()

    def test_invalid_fields_cannot_break_swift_decoding(self):
        for total in (True, 0, -1, 10**14, 2**63, "1200", 1.5):
            with self.assertLogs("radar", level="WARNING") as logs:
                result = imp.model_metadata({"createdAt": "2025-02-29", "safetensors": {"total": total}})
            self.assertIn("parameters", " ".join(logs.output))
            self.assertIn("released", " ".join(logs.output))
            self.assertIsNone(result["released"])
            self.assertIsNone(result["parameters"])

    def test_invalid_license_cannot_break_utf8_output(self):
        for value in ("mit\ud800", "x" * 129, "cc\nby", "mit\x00", ["mit"]):
            with self.subTest(value=value), self.assertLogs("radar", level="WARNING") as logs:
                models = [{"leaderboardId": "org/model"}]
                imp.enrich_models(models, Mock(return_value={
                    "cardData": {"license": value}, "createdAt": "2024-02-29",
                    "safetensors": {"total": 123},
                }))
                self.assertIn("invalid license for org/model", " ".join(logs.output))
                with tempfile.TemporaryDirectory() as d:
                    out = Path(d) / "manifest.json"
                    imp.write_atomic(out, {"models": models})
                    row = json.loads(out.read_bytes())["models"][0]
                self.assertIsNone(row["license"])
                self.assertEqual(row["released"], "2024-02-29")
                self.assertEqual(row["parameters"], 123)


class MainTests(unittest.TestCase):
    def run_main(self, config, out):
        with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
            json.dump(config, f)
            f.flush()
            fetch = Mock()
            result = imp.main(["--catalog", str(CATALOG_FILE), "--config-file", f.name, "--out", str(out), "--no-metadata"], fetcher=fetch)
            fetch.assert_not_called()
            return result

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

    def test_lookup_outage_then_recovery_preserves_published_file(self):
        target = "openai/whisper-large-v3"
        offline = False

        def fetch(model_id, timeout):
            if model_id != target:
                return {"cardData": {"license": "mit"}}
            if offline:
                raise TimeoutError("timed out")
            return {"createdAt": "2025-08-04", "cardData": {"license": "Apache-2.0"},
                    "safetensors": {"total": 123}}

        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "published.json"
            args = ["--catalog", str(CATALOG_FILE), "--config-file", str(HERE / "fixtures/space-config.json"), "--out", str(out)]
            self.assertEqual(imp.main(args, fetcher=fetch), 0)
            original = out.read_bytes()
            with patch.object(imp, "write_atomic") as write:
                offline = True
                with self.assertLogs("radar", level="WARNING") as logs:
                    self.assertEqual(imp.main(args, fetcher=fetch), 0)
                self.assertIn(target, " ".join(logs.output))
                offline = False
                self.assertEqual(imp.main(args, fetcher=fetch), 0)
                write.assert_not_called()
            self.assertEqual(out.read_bytes(), original)

    def test_unchanged_metadata_ignores_downloads_and_timestamp(self):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "v1.json"
            args = ["--catalog", str(CATALOG_FILE), "--config-file", str(HERE / "fixtures/space-config.json"), "--out", str(out)]
            fetch = Mock(return_value={"createdAt": "2025-08-04", "downloads": 5})
            self.assertEqual(imp.main(args, fetcher=fetch), 0)
            first = json.loads(out.read_text())
            self.assertTrue(any(m["released"] == "2025-08-04" for m in first["models"]))
            self.assertTrue(all("downloads" not in m for m in first["models"]))
            first["generatedAt"] = "2020-01-01T00:00:00Z"
            out.write_text(json.dumps(first))
            fetch.return_value["downloads"] = 10
            with patch.object(imp, "write_atomic") as write:
                self.assertEqual(imp.main(args, fetcher=fetch), 0)
                write.assert_not_called()

    def test_heartbeat_updates_only_a_missing_or_old_checked_at(self):
        now = dt.datetime.now(dt.timezone.utc)
        stamp = lambda when: when.strftime(imp.TIME_FORMAT)
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "v1.json"
            self.assertEqual(self.run_main(FIXTURE, out), 0)
            published = json.loads(out.read_text())
            self.assertEqual(published["checkedAt"], published["generatedAt"])
            published["generatedAt"] = "2020-01-01T00:00:00Z"
            cases = [(None, True), (stamp(now - dt.timedelta(days=7)), True), ("soon", True), (5, True),
                     (stamp(now + dt.timedelta(days=30)), True),
                     (stamp(now - dt.timedelta(days=1)), True), (stamp(now), False)]
            for checked, rewritten in cases:
                with self.subTest(checked=checked):
                    before = {k: v for k, v in published.items() if k != "checkedAt"}
                    if checked is not None:
                        before["checkedAt"] = checked
                    out.write_text(json.dumps(before))
                    original = out.read_bytes()
                    self.assertEqual(self.run_main(FIXTURE, out), 0)
                    if not rewritten:
                        self.assertEqual(out.read_bytes(), original)
                        continue
                    after = json.loads(out.read_text())
                    self.assertGreaterEqual(after["checkedAt"], stamp(now))
                    self.assertEqual({**after, "checkedAt": None}, {**before, "checkedAt": None})

    def test_new_utc_day_refreshes_the_stamp_even_after_a_late_run(self):
        last_second = NOW - dt.timedelta(seconds=1)
        self.assertTrue(imp.heartbeat_due({"checkedAt": last_second.strftime(imp.TIME_FORMAT)}, NOW))
        end_of_day = NOW + dt.timedelta(hours=23, minutes=59)
        self.assertFalse(imp.heartbeat_due({"checkedAt": NOW.strftime(imp.TIME_FORMAT)}, end_of_day))

    def test_a_failed_source_check_does_not_advance_the_stamp(self):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "v1.json"
            self.assertEqual(self.run_main(FIXTURE, out), 0)
            saved = json.loads(out.read_text())
            saved["checkedAt"] = NOW.strftime(imp.TIME_FORMAT)
            out.write_text(json.dumps(saved))
            with self.assertLogs("radar", level="ERROR"):
                self.assertNotEqual(self.run_main({"components": []}, out), 0)
            self.assertEqual(json.loads(out.read_text()), saved)


if __name__ == "__main__":
    unittest.main()
