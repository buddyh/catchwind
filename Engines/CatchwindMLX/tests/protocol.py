"""Exercise the real helper with network denied and the model directory read-only."""
import argparse
import array
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import select
import stat
import struct
import subprocess
import tempfile
import time
import wave

parser = argparse.ArgumentParser()
parser.add_argument("helper", type=Path)
parser.add_argument("model", type=Path)
parser.add_argument("wav", type=Path)
parser.add_argument("--expect", required=True, help="Known reference text for the WAV")
parser.add_argument("--second-wav", type=Path)
parser.add_argument("--second-expect")
args = parser.parse_args()
helper, model = args.helper.resolve(), args.model.resolve()


def require(condition, failure):
    if not condition:
        raise AssertionError(failure)


def load(path):
    with wave.open(str(path), "rb") as wav:
        require((wav.getnchannels(), wav.getframerate(), wav.getsampwidth()) == (1,16000,2),
                "expected 16-bit, mono, 16 kHz PCM")
        pcm = array.array("h", wav.readframes(wav.getnframes()))
        return array.array("f", (v / 32768.0 for v in pcm)).tobytes()


def frame(pcm, language=b"en"):
    return struct.pack("<I2s", len(pcm) // 4, language) + pcm


def take(stream, count):
    data = bytearray()
    while len(data) < count:
        ready, _, _ = select.select([stream], [], [], 60)
        require(ready, "helper response timed out")
        part = os.read(stream.fileno(), count - len(data))
        require(part, "unexpected EOF")
        data.extend(part)
    return bytes(data)


def reply(p):
    n, = struct.unpack("<I", take(p.stdout, 4))
    require(n < 65536, "unexpected reply size or stdout pollution")
    return take(p.stdout, n).decode("utf-8")


def words(text):
    return re.findall(r"\w+", text.casefold())


def run(tmp, requests=None, bad=None, use_model=model, invalid_model=False, pins=None):
    env = dict(HOME=tmp, CFFIXED_USER_HOME=tmp, TMPDIR=tmp, PATH="/usr/bin:/bin")
    profile = ('(version 1)(allow default)(deny network*)(deny file-write* (subpath (param "MODEL")))'
               '(deny file-read-data (literal (param "FINDER")))')
    arguments = [str(helper), str(use_model)]
    if pins is not None:
        arguments.append(base64.b64encode(json.dumps(pins).encode()).decode("ascii"))
    start = time.monotonic()
    p = subprocess.Popen(["/usr/bin/sandbox-exec", "-D", "MODEL="+str(use_model),
                          "-D", "FINDER="+str(use_model/".DS_Store"), "-p",
                          profile, *arguments], env=env, cwd=tmp,
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        if not invalid_model:
            require(reply(p) == "READY", "first message must be READY")
            elapsed = time.monotonic() - start
            if requests:
                print("Ready in %.3f seconds" % elapsed, flush=True)
            for label, packet, reference in requests or []:
                before = time.monotonic()
                for a,b in ((0,1),(1,5),(5,9),(9,len(packet))):
                    p.stdin.write(packet[a:b])
                    p.stdin.flush()
                transcript = reply(p)
                require(words(transcript)==words(reference), "unexpected words for " + label)
                if not reference:
                    require(transcript=="", "silence reply must have length zero")
                print(label, "matched in %.3f seconds" % (time.monotonic()-before), flush=True)
        if bad is not None:
            p.stdin.write(bad)
        p.stdin.close()
        rc = p.wait(timeout=8)
        require((rc != 0) == (bad is not None or invalid_model), "wrong exit status")
        require(not p.stdout.read() and not p.stderr.read(), "unexpected stdout or stderr")
    finally:
        if p.poll() is None:
            p.kill()
        p.wait()


def model_state():
    state = {}
    for path in model.iterdir():
        info = path.lstat()
        require(stat.S_ISREG(info.st_mode), "model fixture contains a non-regular file")
        state[path.name] = (info.st_size, info.st_mtime_ns)
    return state


contents = helper.parents[1]
require((contents / "Frameworks/Cmlx.framework/Resources/default.metallib").is_file(), "missing Metal library")
require((contents / "Resources/CatchwindMLX-Licenses.txt").is_file(), "missing dependency notices")
for binary in [helper] + [contents/"Frameworks"/(name+".framework")/name for name in ("Cmlx","MLX","MLXNN")]:
    data = binary.read_bytes()
    require(os.fsencode(Path.home()) + b"/" not in data, "personal build path in " + binary.name)
    require(b"HF_TOKEN" not in data, "unexpected Hub client in " + binary.name)
initial = model_state()
root = Path(__file__).resolve().parents[1]
layouts = json.loads((root / "model.json").read_bytes())
assets = set(initial) - {".DS_Store"}
matches = [name for name, spec in layouts.items() if set(spec["files"]) == assets]
require(len(matches)==1, "unknown test model layout")
catalog = json.loads((root.parents[1] / "data/runtime-catalog.json").read_bytes())
entry = next(m for m in catalog["models"] if m["file"] == matches[0])
codes = ["tl" if code == "fil" else code for code in entry["languages"]]
sample = load(args.wav)
checks = [("short",frame(sample),args.expect),("one silent sample",frame(bytes(4)),""),
          ("maximum silent packet",frame(bytes(480000*4)),"")]
for code in codes:
    require(len(code) == 2, "catalog language cannot fit in a packet")
    checks.append((f"silent {code}", frame(bytes(4), code.encode("ascii")), ""))
if args.second_wav:
    require(args.second_expect, "supply expected words for the second WAV")
    second = load(args.second_wav)
    checks += [("second",frame(second),args.second_expect),("repeat",frame(sample),args.expect)]
    combined = (second + bytes(32000) + sample + bytes(32000)) * 2
    if len(combined) <= 480000*4:
        expected = " ".join([args.second_expect,args.expect]*2)
        checks.append(("multi-window",frame(combined),expected))
with tempfile.TemporaryDirectory() as tmp:
    run(tmp, requests=checks)
    for label, packet in [
        ("zero count",struct.pack("<I2s",0,b"en")),
        ("oversize count",struct.pack("<I2s",480001,b"en")),
        ("truncated count",b"\x10"),
        ("truncated PCM",struct.pack("<I2s",8,b"en")+bytes(5)),
        ("nonfinite",frame(struct.pack("<f",float("nan")))),
        ("invalid code",struct.pack("<I2s",1,b"??")+bytes(4)),
    ]:
        run(tmp,bad=packet)
        print("Rejected",label,flush=True)
    if codes == ["en"]:
        run(tmp, bad=frame(bytes(4), b"fr"))
        print("Rejected unsupported language", flush=True)
    # Replay an additional reviewed checkpoint without changing the helper.
    # All mutations target a private config copy, never a source model asset.
    additional = Path(tmp)/"another.mlx"
    additional.mkdir()
    for name in assets - {"config.json"}:
        os.link(model/name, additional/name)
    config = additional/"config.json"
    config.write_bytes((model/"config.json").read_bytes())
    pins = dict(entry, file=additional.name)
    run(tmp, use_model=additional, invalid_model=True)
    run(tmp, use_model=model, pins=entry, invalid_model=True)
    run(tmp, use_model=additional, pins=dict(pins, languages=["xx"]), invalid_model=True)
    run(tmp, use_model=additional, pins=dict(pins, assets=pins["assets"][:-1]), invalid_model=True)
    run(tmp, requests=checks[:1], use_model=additional, pins=pins)
    uppercase = [dict(asset, sha256=asset["sha256"].upper()) for asset in pins["assets"]]
    run(tmp, requests=checks[:1], use_model=additional, pins=dict(pins, assets=uppercase))
    print("Accepted additional pinned export. Rejected missing pins, replacement and bad metadata.", flush=True)
    changed = json.loads(config.read_bytes())
    changed.get("thinker_config", changed)["audio_token_id"] = 42
    config.write_text(json.dumps(changed))
    run(tmp, use_model=additional, pins=pins, invalid_model=True)
    updated = [dict(a, bytes=config.stat().st_size, sha256=hashlib.sha256(config.read_bytes()).hexdigest())
               if a["path"] == config.name else a for a in pins["assets"]]
    run(tmp, use_model=additional, pins=dict(pins, assets=updated), invalid_model=True)
    print("Rejected altered and re-pinned incompatible audio token configurations", flush=True)
    broken = Path(tmp)/"broken"
    broken.mkdir()
    run(tmp,use_model=broken,invalid_model=True)
    print("Rejected missing model",flush=True)
    for name in assets:
        if name=="config.json":
            (broken/name).write_bytes(bytes(initial[name][0]))
        else:
            os.link(model/name,broken/name)
    run(tmp,use_model=broken,invalid_model=True)
    print("Rejected altered configuration",flush=True)
    (broken/"config.json").replace(Path(tmp)/"bad-config")
    os.link(model/"config.json", broken/"config.json")
    finder = broken/".DS_Store"
    finder.write_bytes(b"unreadable by the helper")
    run(tmp, use_model=broken)
    print("Accepted regular Finder metadata with content reads denied", flush=True)
    finder.unlink()
    finder.symlink_to(broken/"config.json")
    run(tmp, use_model=broken, invalid_model=True)
    finder.unlink()
    finder.mkdir()
    run(tmp, use_model=broken, invalid_model=True)
    finder.rmdir()
    os.mkfifo(finder)
    run(tmp, use_model=broken, invalid_model=True)
    finder.unlink()
    print("Rejected Finder metadata symlink, directory and FIFO", flush=True)
    (broken/"extra.safetensors").write_bytes(b"unverified")
    run(tmp,use_model=broken,invalid_model=True)
    print("Rejected unverified weights", flush=True)
require(model_state() == initial,"model files changed during inference")
print("PASS. Network denied. Model directory unchanged. Clean binary channel and shutdown.")
