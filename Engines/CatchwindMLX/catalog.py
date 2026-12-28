"""Build a closed list of supported checkpoints from the app's versioned runtime catalog."""

import json
from pathlib import Path
import re

SOURCE = Path(__file__).resolve().parent
CATALOG = SOURCE.parents[1] / "data/runtime-catalog.json"


def model_table(catalog: dict, layouts: dict) -> str:
    """Fail at build time on a catalog or layout mismatch, before parsing any model."""
    models = [m for m in catalog["models"] if m["file"].endswith(".mlx")]
    if len(models) != len(layouts) or {m["file"] for m in models} != set(layouts):
        raise ValueError("Every MLX package must have exactly one approved loader")
    lines = ["import MLXAudioSTT", "", "let checkpoints: [Checkpoint] = ["]
    for model in models:
        name = model["file"]
        spec = layouts[name]
        revision = model["revision"]
        if not re.fullmatch(r"[a-z0-9.-]+\.mlx", name) or not re.fullmatch(r"[0-9a-f]{40}", revision):
            raise ValueError("Invalid MLX package or revision")
        base = f'https://huggingface.co/{spec["source"]}/resolve/{revision}/'
        paths = [entry["path"] for entry in model["assets"]]
        if sorted(paths) != sorted(spec["files"]) or len(paths) != len(set(paths)):
            raise ValueError(f"Unexpected assets for {name}")
        if sum(a["bytes"] for a in model["assets"]) != model["bytes"]:
            raise ValueError(f"Incorrect package size for {name}")
        codes = ["tl" if value == "fil" else value for value in model["languages"]]
        if not codes or len(codes) != len(set(codes)) or any(not re.fullmatch("[a-z]{2}", c) for c in codes):
            raise ValueError(f"Unsupported language codes for {name}")
        if spec["layout"] == "aispeechBF16" and codes != ["en"]:
            raise ValueError("AISpeech ASR 1206 is English only")
        lines.append(f'    Checkpoint(name: "{name}", layout: .{spec["layout"]},')
        lines.append(f'               languages: {json.dumps(codes)}, files: [')
        for item in model["assets"]:
            path, size, digest = item["path"], item["bytes"], item["sha256"]
            if (item["url"] != base + path or not re.fullmatch(r"[a-z0-9_]+\.[a-z0-9]+", path)
                    or type(size) is not int or size <= 0 or not re.fullmatch(r"[a-f0-9]{64}", digest)):
                raise ValueError(f"Invalid asset pin for {name}")
            lines.append(f'        ("{path}", {size}, "{digest}"),')
        lines.append("    ]),")
    return "\n".join(lines + ["]", ""])


def generate_table() -> str:
    return model_table(json.loads(CATALOG.read_bytes()), json.loads((SOURCE / "model.json").read_bytes()))
