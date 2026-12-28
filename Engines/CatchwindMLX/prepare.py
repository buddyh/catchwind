"""Resolve a strict build-time subset of the seven upstream projects in inputs.json."""

import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile

from catalog import generate_table

SOURCE = Path(__file__).resolve().parent
MANIFEST = SOURCE / "inputs.json"
LOCK = json.loads(MANIFEST.read_bytes())
WORK = Path(sys.argv[1]).resolve()
OUTPUT = WORK / ".dependencies"


def fetch(url: str, digest: str, limit: int) -> bytes:
    """Fetch only public GitHub archives with their pinned SHA-256."""
    if not url.startswith(("https://github.com/", "https://codeload.github.com/")):
        raise ValueError("Unexpected download host")
    data = subprocess.check_output([
        "curl", "-q", "--proto", "=https", "--proto-redir", "=https", "-fsSL",
        "--max-time", "180", "--max-filesize", str(limit), "--retry", "2", url,
    ])
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("Unexpected digest for " + url)
    return data


def extract_sources(root: Path, key: str, spec: dict) -> None:
    """Extract regular files only. Do not use an existing source checkout."""
    url = f"https://codeload.github.com/{spec['repo']}/tar.gz/{spec['rev']}"
    archive = fetch(url, spec["sha256"], 50 * 1024**2)
    count = 0
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        for entry in tar:
            if not entry.isfile() or "/" not in entry.name:
                continue
            rel = entry.name.split("/", 1)[1]
            if not rel.startswith(tuple(spec["include"]) + ("LICENSE", "COPYING", "NOTICE")):
                continue
            if rel in spec.get("exclude", []):
                continue
            if rel.startswith("/") or ".." in Path(rel).parts or entry.size > 9 * 1024**2:
                raise ValueError("Invalid archive entry")
            if rel.endswith((".gguf", ".safetensors", ".pt", ".onnx", ".mlmodel")):
                raise ValueError("Unexpected model weights in source")
            dest = root / key / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(tar.extractfile(entry).read())
            count += 1
    if not count or not list((root / key).glob("LICENSE*")):
        raise ValueError("Missing source or license for " + key)


def extract_framework(root: Path, name: str, spec: dict) -> None:
    """Use the upstream Metal library and arm64 slice. No local shader tools are needed."""
    archive = fetch(spec["url"], spec["sha256"], spec["size"])
    prefix = f"{name}.xcframework/macos-arm64_x86_64/{name}.framework/Versions/A/"
    bundle = root / "Frameworks" / (name + ".framework")
    version = bundle / "Versions" / "A"
    with zipfile.ZipFile(io.BytesIO(archive)) as framework:
        for entry in framework.infolist():
            if entry.is_dir() or not entry.filename.startswith(prefix):
                continue
            rel = entry.filename[len(prefix):]
            if rel.startswith("_CodeSignature/") or "x86_64" in rel or rel.endswith(".abi.json"):
                continue
            if rel.startswith("/") or ".." in Path(rel).parts or entry.file_size > 55 * 1024**2:
                raise ValueError("Invalid framework member")
            output = version / rel
            output.parent.mkdir(parents=True, exist_ok=True)
            if rel == name:
                with tempfile.NamedTemporaryFile(dir=root) as universal:
                    universal.write(framework.read(entry))
                    universal.flush()
                    subprocess.run(["xcrun", "lipo", "-thin", "arm64", universal.name,
                                    "-output", str(output)], check=True)
                output.chmod(0o755)
            else:
                output.write_bytes(framework.read(entry))
    if not (version / name).is_file():
        raise ValueError("Missing arm64 runtime")
    (bundle / "Versions" / "Current").symlink_to("A")
    for component in [name, "Headers", "Modules", "Resources"]:
        if (version / component).exists():
            (bundle / component).symlink_to("Versions/Current/" + component)


def replace_once(text: str, old: str, new: str) -> str:
    if text.count(old) != 1:
        raise ValueError("Pinned source layout has changed")
    return text.replace(old, new)


def replace_region(text: str, start: str, end: str, new: str) -> str:
    if text.count(start) != 1 or text.count(end) != 1:
        raise ValueError("Unexpected upstream loader layout")
    return replace_once(text, text[text.index(start):text.index(end, text.index(start))], new)


def make_local_only(root: Path) -> None:
    """Apply scoped changes only to scratch copies of the two pinned packages."""
    transformers = root / "swift-transformers/Sources"
    tokenizer = transformers / "Tokenizers/Tokenizer.swift"
    text = replace_region(
        tokenizer.read_text(), "    /// Loads a tokenizer from a pre-trained model on the Hugging Face Hub.",
        "// MARK: - Tokenizer model classes", "}\n\n",
    )
    tokenizer.write_text("// Catchwind omits repository and folder loaders.\n" + text)
    parser = transformers / "Hub/YYJSONParser.swift"
    text = replace_once(parser.read_text(), "enum YYJSONParser {", "public enum YYJSONParser {")
    text = replace_once(text, "    static func parseToConfig(", "    public static func parseToConfig(")
    parser.write_text("// Catchwind exposes the existing byte parser for local tokenization.\n" + text)

    path = root / "mlx-audio-swift/Sources/MLXAudioSTT/Models/Qwen3ASR/Qwen3ASR.swift"
    text = replace_once(path.read_text(), "import HuggingFace", "import Hub")
    text = replace_region(
        text, "    /// Generate `tokenizer.json`", '        let vocabURL = modelDir.appendingPathComponent("vocab.json")',
        '    static func localTokenizer(in modelDir: URL) throws -> Tokenizers.Tokenizer {\n',
    )
    text = replace_once(text, "return  // Can't generate without vocab + merges", "throw CocoaError(.fileNoSuchFile)")
    text = replace_region(
        text, "        try tokenizerJSON.write(", "    public static func fromModelDirectory(",
        """        return try AutoTokenizer.from(
            tokenizerConfig: YYJSONParser.parseToConfig(Data(contentsOf: tokenizerConfigURL)),
            tokenizerData: YYJSONParser.parseToConfig(Data(tokenizerJSON.utf8))
        )
    }

""",
    )
    text = replace_region(
        text, "        // Generate tokenizer.json if missing", "        // Sanitize weights",
        """        model.tokenizer = try layout.tokenizer(in: modelDir)
        let weights = try MLX.loadArrays(url: modelDir.appendingPathComponent("model.safetensors"))

""",
    )
    text = replace_once(text, "public static func fromModelDirectory(_ modelDir: URL)",
                        "public static func fromModelDirectory(_ modelDir: URL, layout: QwenLayout)")
    text = replace_once(text, "Qwen3ASRModel.sanitize(weights: weights, skipLmHead: skipLmHead)",
                        "try Qwen3ASRModel.sanitize(weights: layout.weightNames(weights), skipLmHead: skipLmHead)")
    path.write_text("// Catchwind loads one verified local checkpoint in memory.\n" + text)


def prepare() -> None:
    table = generate_table()
    WORK.mkdir(parents=True, exist_ok=True)
    key = hashlib.sha256(MANIFEST.read_bytes() + Path(__file__).read_bytes()).hexdigest()
    if OUTPUT.exists():
        if (OUTPUT / ".input-key").read_text() != key:
            raise ValueError("Build inputs changed. Use a fresh scratch directory.")
    else:
        with tempfile.TemporaryDirectory(dir=WORK) as tmp:
            root = Path(tmp) / "sources"
            for name, spec in LOCK["sources"].items():
                extract_sources(root, name, spec)
            make_local_only(root)
            for name, spec in LOCK["frameworks"].items():
                extract_framework(root, name, spec)
            (root / ".input-key").write_text(key)
            root.rename(OUTPUT)
    shutil.copyfile(SOURCE / "Package.swift", WORK / "Package.swift")
    shutil.copytree(SOURCE / "Sources", WORK / "Sources", dirs_exist_ok=True)
    shutil.copyfile(SOURCE / "Adapter/QwenLayout.swift",
                    OUTPUT / "mlx-audio-swift/Sources/MLXAudioSTT/QwenLayout.swift")
    (WORK / "Sources/ModelFiles.swift").write_text(table)


if __name__ == "__main__":
    prepare()
