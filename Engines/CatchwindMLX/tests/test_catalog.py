"""The helper must derive asset pins from the same catalog as the downloader."""
import copy
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from catalog import CATALOG, SOURCE, model_table


class CheckpointTests(unittest.TestCase):
    def setUp(self):
        self.layouts = json.loads((SOURCE / "model.json").read_bytes())
        self.catalog = json.loads(CATALOG.read_bytes())
        self.models = {m["file"]: m for m in self.catalog["models"] if m["file"].endswith(".mlx")}

    def test_every_asset_pin_and_wire_language_is_embedded(self):
        source = model_table(self.catalog, self.layouts)
        for name, model in self.models.items():
            self.assertIn(f'Checkpoint(name: "{name}"', source)
            for asset in model["assets"]:
                self.assertIn(f'("{asset["path"]}", {asset["bytes"]}, "{asset["sha256"]}")', source)
        self.assertIn('"tl"', source)
        self.assertNotIn('"fil"', source)
        self.assertNotIn('"yue"', source)

    def test_unsupported_packages_and_assets_are_rejected(self):
        model = self.models["aispeech-asr-1206.mlx"]
        first = model["assets"][0]
        for bad in [
            {"languages": ["en","de"]},
            {"file": "another.mlx"},
            {"bytes": model["bytes"] + 1},
            {"assets": model["assets"][:-1]},
            {"assets": model["assets"] + [first]},
            {"assets": [{**first, "path": "../config.json"}] + model["assets"][1:]},
            {"assets": [{**first, "url": first["url"].replace("AISpeech/", "Other/")}] + model["assets"][1:]},
            {"assets": [{**first, "sha256": "unknown"}] + model["assets"][1:]},
        ]:
            with self.subTest(keys=list(bad)), self.assertRaises(ValueError):
                other = copy.deepcopy(self.models["qwen3-asr-0.6b.mlx"])
                model_table({"models": [other, {**model, **bad}]}, self.layouts)


if __name__ == "__main__":
    unittest.main()
