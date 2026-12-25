"""Exercise the public command contract on a real process, including exit codes."""
import json,subprocess
from pathlib import Path
from calibration_smoke import invoke, mutate
ROOT=Path(__file__).resolve().parents[1]
CLI=ROOT/"_build/js/debug/build/cmd/main/main.js"
hex_data=(ROOT/"fixtures/integer-intel.hex").read_text().strip()
for op in ["read","rewrite","points_csv","analog_csv"]:
 request=json.dumps(dict(schema="moonc3d/1",op=op,hex=hex_data,residual_scale=0.5))
 r=subprocess.run(["node",str(CLI),request],capture_output=True,encoding="utf-8")
 assert r.returncode==0,r.stderr
 response=json.loads(r.stdout)
 assert response["schema"]=="moonc3d/1" and "result" in response
for request in ['{}','{"schema":"moonc3d/2"}','{"schema":"a","schema":"b"}']:
 r=subprocess.run(["node",str(CLI),request],capture_output=True,encoding="utf-8")
 assert r.returncode!=0
 assert "error" in json.loads(r.stdout)
r=subprocess.run(["node",str(CLI)],capture_output=True,encoding="utf-8")
assert r.returncode!=0 and "error" in json.loads(r.stdout)
print("CLI: four successful operations and four failure contracts passed")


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
result = subprocess.run(["node", str(CLI), json.dumps(request)], capture_output=True,
                        encoding="utf-8", check=True)
rewritten = bytes.fromhex(json.loads(result.stdout)["result"]["hex"])
assert invoke(rewritten)["result"] == trial
for invalid in [label_fixture(b"L", b"L"), label_fixture(b" ")]:
    assert "error" in invoke(invalid)
print("CLI: partial point labels, default rewrite, duplicate and blank controls passed")
