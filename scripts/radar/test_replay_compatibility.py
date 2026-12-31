"""Offline tests for the historical model replay."""
import json
import unittest

import replay_compatibility as replay


class ReplayTests(unittest.TestCase):
    def test_no_later_engine_or_model_metadata_in_historical_column(self):
        meta = {"id": replay.NANO, "sha": "abc", "lastModified": "2026-12-04T23:00:00Z",
                "siblings": [{"rfilename": "tokenizer.json", "blobId": "a"},
                             {"rfilename": "tokenizer_config.json", "blobId": "b"}]}
        catalogs = {"0.5.2": {}, "0.6.0": {replay.NANO.lower(): {"file": "new.gguf"}}}

        def at(day):
            return replay.inspect(day, replay.NANO, "abc", "", catalogs, {"model.safetensors"},
                                  lambda url: (url, json.dumps(meta).encode()))

        self.assertIsNone(at("2026-12-04")["catalogFileThen"])
        self.assertEqual(at("2026-12-04")["catalogFileFrozen060"], "new.gguf")
        self.assertEqual(at("2026-12-07")["catalogFileThen"], "new.gguf")
        with self.assertRaises(ValueError):
            at("2026-12-03")
        meta["sha"] = "different"
        with self.assertRaises(ValueError):
            at("2026-12-04")

    def test_missing_historical_database_is_distinct_from_no_match(self):
        meta = {"id": "Org/Model", "sha": "first", "lastModified": "2025-01-01T12:34:56Z",
                "siblings": [{"rfilename": "weights.nemo", "blobId": "a"}]}
        catalogs = {"0.2.4": {}, "0.6.0": {"org/model": {"file": "later.gguf"}}}

        def at(day):
            return replay.inspect(day, "Org/Model", "first", "", catalogs, {"model.safetensors"},
                                  lambda url: (url, json.dumps(meta).encode()))

        early = at("2025-08-08")
        self.assertEqual(early["catalogStatusThen"], "before-first-release")
        self.assertIsNone(early["engineThen"])
        self.assertIsNone(early["catalogFileThen"])
        self.assertEqual(early["tokenizerFileIDs"], {})
        self.assertEqual(early["catalogFileFrozen060"], "later.gguf")
        self.assertEqual(at("2026-06-19")["catalogStatusThen"], "no-release-database")
        self.assertEqual(at("2026-09-24")["catalogStatusThen"], "no-release-database")
        self.assertEqual(at("2026-09-25")["catalogStatusThen"], "no-match")
        self.assertEqual(at("2026-09-25")["engineThen"], "0.2.4")

    def test_split_tokenizer_files_are_compared_independently(self):
        files = [{"rfilename": name, "blobId": "a"} for name in ("vocab.json", "merges.txt")]
        meta = {"id": "Org/Model", "sha": "first", "lastModified": "2022-09-27T12:34:56Z",
                "siblings": files}

        def tokens():
            result = replay.inspect("2022-09-27", "Org/Model", "first", "", {"0.6.0": {}},
                                    {"model.safetensors"}, lambda url: (url, json.dumps(meta).encode()))
            return result["tokenizerFileIDs"]

        self.assertEqual(tokens(), {"vocab.json": "a", "merges.txt": "a"})
        files[1]["blobId"] = "b"
        self.assertEqual(tokens(), {"vocab.json": "a", "merges.txt": "b"})

    def test_architecture_alone_does_not_match(self):
        config = {"model_type": "qwen3_asr", "dtype": "bfloat16", "audio_token_id": 151676,
                  "eos_token_id": [151643, 151645], "audio_config": {"encoder_layers": 24},
                  "text_config": {"num_hidden_layers": 28, "hidden_size": 2048, "vocab_size": 151936}}
        layout = {"model.safetensors", "tokenizer.json", "tokenizer_config.json", "config.json"}
        self.assertTrue(replay.bf16_candidate(config, layout, layout))
        self.assertFalse(replay.bf16_candidate(config, layout - {"tokenizer.json"}, layout))
        self.assertFalse(replay.bf16_candidate(dict(config, audio_token_id=42), layout, layout))
        self.assertFalse(replay.bf16_candidate(dict(config, audio_config={"encoder_layers": 18}), layout, layout))

    def test_wrong_release_digest_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "catalog changed"):
            replay.catalogs(lambda url: (url, b"wrong"))
