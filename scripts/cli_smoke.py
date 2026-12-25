"""Check a real CLI through pipes, including buffered output on failure."""
import argparse
import json
from pathlib import Path
import subprocess
from calibration_smoke import mutate

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("target", nargs="?", default="js", choices=["js", "native", "wasm", "wasm-gc"])
parser.add_argument("--release", action="store_true")
args = parser.parse_args()
ROOT = Path(__file__).resolve().parents[1]
mode = "release" if args.release else "debug"
folder = ROOT / "_build" / args.target / mode / "build/cmd/main"
if args.target == "js":
    command = ["node", str(folder / "main.js")]
elif args.target == "native":
    command = [str(folder / "main.exe")]
else:
    command = ["moonrun", str(folder / "main.wasm")]
hex_data = (ROOT / "fixtures/integer-intel.hex").read_text().strip()


def run(*arguments):
    proc = subprocess.run(command + list(arguments), capture_output=True, encoding="utf-8", timeout=60)
    assert proc.stdout.strip(), (args.target, proc.returncode, proc.stderr)
    response = json.loads(proc.stdout)
    if "error" in response:
        assert proc.returncode == 1, (proc.returncode, proc.stderr)
        assert isinstance(response["error"], str) and response["error"]
    else:
        assert proc.returncode == 0 and not proc.stderr.strip(), proc.stderr
        assert response["schema"] == "moonc3d/1" and "result" in response
    return response


def invoke(data, op="read"):
    return run(json.dumps(dict(schema="moonc3d/1", op=op, hex=data.hex(), residual_scale=0.5)))


for op in ["read", "rewrite", "points_csv", "analog_csv"]:
    assert "result" in invoke(bytes.fromhex(hex_data), op)
# Do not rely on terminal line buffering: both early argument failures and
# parsing failures must return a complete JSON document, even over a pipe.
for bad in [[], ["{}", "{}"], ["{}"], ['{"schema":"moonc3d/2"}'], ['{"schema":"a","schema":"b"}'],
            ['{"schema":"moonc3d/1","op":"read","hex":"ff"}']]:
    assert "error" in run(*bad)
long_key = "x" * 20000
assert long_key in run(json.dumps({long_key: 0}))["error"]
print(f"CLI {args.target}: four operations and seven failure contracts passed")


# Use independent C3D bytes, not the library's parameter builder. The first
# real label must survive even if it is also the default name for point 2.
def label_fixture(*names):
    width = max(len(s) for s in names)
    payload = bytes([255, 2, width, len(names)])
    payload += b"".join(s.ljust(width) for s in names) + b"\0"
    return mutate(bytes.fromhex(hex_data), {("POINT", "LABELS"): payload})


partial = label_fixture(b"POINT_2")
trial = invoke(partial)["result"]
assert trial["labels"] == ["POINT_2", "POINT_3"]
assert trial["frames"] == invoke(bytes.fromhex(hex_data))["result"]["frames"]
request = dict(schema="moonc3d/1", op="rewrite", hex=partial.hex())
rewritten = bytes.fromhex(run(json.dumps(request))["result"]["hex"])
assert invoke(rewritten)["result"] == trial
for invalid in [label_fixture(b"L", b"L"), label_fixture(b" ")]:
    assert "error" in invoke(invalid)
print("CLI: partial point labels, default rewrite, duplicate and blank controls passed")
