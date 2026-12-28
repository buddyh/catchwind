import hashlib
import json
import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parent))
import engine_catalog as eng  # noqa: E402
import radar_issues  # noqa: E402

SCHEMA = """
CREATE TABLE models(variant, display_name, license_spdx, upstream_repo, published_repo);
CREATE TABLE capabilities(variant, capability, supported);
CREATE TABLE model_languages(variant, lang);
CREATE TABLE downloads(variant, quant, filename, size_bytes);
CREATE TABLE speed(variant, machine, backend, quant, sample, total_ms);
"""


def database(*variants, **changes):
    """The bytes of a catalog.db with one ordinary model per variant."""
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "c.db"
        db = sqlite3.connect(path)
        db.executescript(SCHEMA)
        for v in variants:
            row = {"upstream": f"Org/{v}", "published": f"handy-computer/{v}-gguf", "transcribe": 1,
                   "languages": ["fr", "en", "zh-TW"], "file": f"{v}-Q8_0.gguf", "size": 500, **changes}
            db.execute("INSERT INTO models VALUES (?,?,?,?,?)",
                       (v, f"Model {v}", "MIT", row["upstream"], row["published"]))
            db.execute("INSERT INTO capabilities VALUES (?, 'transcribe', ?)", (v, row["transcribe"]))
            db.executemany("INSERT INTO model_languages VALUES (?,?)", [(v, x) for x in row["languages"]])
            db.execute("INSERT INTO downloads VALUES (?, 'Q8_0', ?, ?)", (v, row["file"], row["size"]))
            db.execute("INSERT INTO downloads VALUES (?, 'Q4_K_M', 'small.gguf', 300)", (v,))
            db.executemany("INSERT INTO speed VALUES (?,?,?,?,?,?)", [
                (v, "m4", "metal", "Q8_0", "jfk", 140.04), (v, "m4", "cpu", "Q8_0", "jfk", 900),
                (v, "m4", "metal", "Q4_K_M", "jfk", 120), (v, "ryzen", "metal", "Q8_0", "jfk", 1),
                (v, "m1", "metal", "Q8_0", "jfk", float("inf"))])
        db.commit()
        db.close()
        return path.read_bytes()


def release_site(latest, **catalogs):
    def opener(url):
        if url.endswith("/latest"):
            return f"{eng.RELEASES}/tag/v{latest}", b""
        version = url.split("/download/v")[1].split("/")[0]
        body = catalogs["v" + version.replace(".", "_")]
        return url, hashlib.sha256(body).hexdigest().encode() + b"  catalog.db\n" if url.endswith(".sha256") else body
    return opener


class EngineCatalogTests(unittest.TestCase):
    def test_reads_the_file_and_mac_times(self):
        found = eng.load("0.6.0", release_site("0.6.0", v0_6_0=database("one")))
        self.assertEqual(found["latest"], "0.6.0")
        self.assertEqual(found["models"], {"org/one": {
            "id": "one", "displayName": "Model one", "license": "mit", "languages": ["en", "fr"],
            "repo": "handy-computer/one-gguf", "quant": "Q8_0", "file": "one-Q8_0.gguf", "bytes": 500,
            "speeds": {"Apple M4": 140.0}, "minEngine": "0.6.0"}})

    def test_a_newer_release_only_adds_models(self):
        found = eng.load("0.6.0", release_site("0.10.0", v0_6_0=database("one"), v0_10_0=database("one", "two")))
        self.assertEqual({k: m["minEngine"] for k, m in found["models"].items()},
                         {"org/one": "0.6.0", "org/two": "0.10.0"})

    def test_an_older_latest_release_is_ignored(self):
        self.assertEqual(len(eng.load("0.6.0", release_site("0.5.9", v0_6_0=database("one")))["models"]), 1)

    def test_unusable_models_are_left_out(self):
        for name, changes in {
            "not speech to text": {"transcribe": 0}, "no English": {"languages": ["fr"]},
            "someone else's files": {"published": "other/one-gguf"}, "no files": {"published": None},
            "path in the file name": {"file": "../one.gguf"}, "size": {"size": "big"},
            "bad repository": {"upstream": "Org/one`x"},
        }.items():
            with self.subTest(name):
                self.assertEqual(eng.load("0.6.0", release_site("0.6.0", v0_6_0=database("one", **changes)))["models"], {})

    def test_a_broken_download_is_refused(self):
        site = release_site("0.6.0", v0_6_0=database("one"))
        with self.assertRaises(ValueError):
            eng.load("0.6.0", lambda url: (url, b"0" * 64) if url.endswith(".sha256") else site(url))
        with self.assertRaises(ValueError):
            eng.latest_version(lambda url: ("https://github.com/login", b""))

    def test_an_endless_query_is_stopped(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder).resolve() / "c.db"
            db = sqlite3.connect(path)
            db.executescript(SCHEMA.replace("CREATE TABLE models(variant, display_name, license_spdx, upstream_repo, published_repo);", """
                CREATE VIEW models AS WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n)
                SELECT x AS variant, x AS display_name, x AS license_spdx, x AS upstream_repo, x AS published_repo FROM n;"""))
            db.execute("INSERT INTO capabilities VALUES (-1, 'transcribe', 1)")
            db.commit()
            db.close()
            with patch.object(eng, "QUERY_SECONDS", 0.2), self.assertRaises(sqlite3.OperationalError):
                eng.read_models(path)

    def entry(self, **changes):
        file = {"rfilename": "one-Q8_0.gguf", "size": 501, "lfs": {"sha256": "a" * 64}, **changes}
        record = json.dumps({"sha": "b" * 40, "siblings": [{"rfilename": "README.md"}, file]}).encode()
        model = eng.load("0.6.0", release_site("0.6.0", v0_6_0=database("one")))["models"]["org/one"]
        return eng.catalog_entry("Org/one", model, lambda url: (url, record))

    def test_entry_has_every_field_the_app_needs(self):
        root = Path(__file__).resolve().parents[2]
        ours = json.loads((root / "data/runtime-catalog.json").read_text())["models"][0]
        entry = self.entry()
        self.assertEqual(list(entry), list(ours))
        self.assertEqual(entry["url"], f"https://huggingface.co/handy-computer/one-gguf/resolve/{'b' * 40}/one-Q8_0.gguf")
        self.assertEqual((entry["license"], entry["sha256"], entry["bytes"]), ("MIT", "a" * 64, 501))

    def test_entry_needs_a_real_hash_and_file(self):
        for changes in ({"lfs": {"sha256": "x"}}, {"size": -1}, {"rfilename": "other.gguf"}):
            with self.subTest(changes), self.assertRaises(ValueError):
                self.entry(**changes)

    def test_issue_shows_the_entry(self):
        model = {"engineFile": {"repo": "r", "file": "one-Q8_0.gguf", "bytes": 501, "minEngine": "0.6.0",
                                "speeds": {"Apple M4": 140.0}}, "entry": self.entry()}
        text = radar_issues.how_to_add(model)
        self.assertEqual(json.loads(text.split("```json\n")[1].split("\n```")[0]), model["entry"])
        self.assertIn("`Apple M4` `140.0` ms", text)
        self.assertNotIn("different name", text)
        model["engineFile"]["madeFrom"] = "org/one"
        self.assertIn("made from `org/one`", radar_issues.how_to_add(model))
        self.assertNotIn("```", radar_issues.how_to_add({"engineFile": None}))


if __name__ == "__main__":
    unittest.main()
