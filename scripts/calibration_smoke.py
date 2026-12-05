#!/usr/bin/env python3
"""Independent binary/CLI regressions for calibration and point-only C3D.

No MoonBit fixture builder or reader is used to construct the mutations.
Expected policy: c3d.org/HTML/Documents/{analogscale,analogoffset,
analoggenscale,analogused1}.htm. py-c3d's permissive missing-coefficient
fallback is deliberately NOT used as the oracle for malformed calibration.
"""
import json
import math
from pathlib import Path
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "_build/js/debug/build/cmd/main/main.js"
OPS = ("read", "rewrite", "points_csv", "analog_csv")


def endian(data):
    return ">" if data[(data[0] - 1) * 512 + 3] == 86 else "<"


def records(data):
    e = endian(data)
    pos = (data[0] - 1) * 512 + 4
    result, groups = [], {}
    while data[pos] and data[pos + 1]:
        n, gid = struct.unpack_from("bb", data, pos)
        name = data[pos + 2:pos + 2 + abs(n)].decode("ascii")
        link = pos + 2 + abs(n)
        offset, = struct.unpack_from(e + "H", data, link)
        assert offset >= 2, "fixture records must have explicit offsets"
        payload = data[link + 2:link + offset]
        result.append((n, gid, name, payload))
        if gid < 0:
            groups[-gid] = name
        pos = link + offset
    return result, groups


def number(e, values, width=4):
    dims = [] if len(values) == 1 else [len(values)]
    return struct.pack("bB", width, len(dims)) + bytes(dims) + struct.pack(e + ("f" if width == 4 else "h") * len(values), *values) + b"\0"


def mutate(data, replacements=None, remove=(), point_only=False, subframes=0):
    e = endian(data)
    rs, groups = records(data)
    replacements = replacements or {}
    entries = []
    for n, gid, name, payload in rs:
        key = (groups.get(gid), name)
        if key in remove:
            continue
        entries.append((n, gid, name, replacements.get(key, payload)))
    size = 4 + sum(4 + abs(n) + len(p) for n, _, _, p in entries) + 2
    blocks = (size + 511) // 512
    data_block = data[0] + blocks
    metadata = bytearray([0, 0, blocks, data[(data[0] - 1) * 512 + 3]])
    for n, gid, name, p in entries:
        if groups.get(gid) == "POINT" and name == "DATA_START":
            p = number(e, [data_block], 2)
        metadata += struct.pack("bb", n, gid) + name.encode("ascii") + struct.pack(e + "H", len(p) + 2) + p
    metadata += b"\0\0"
    metadata += bytes(blocks * 512 - len(metadata))
    original_start = (struct.unpack_from(e + "H", data, 16)[0] - 1) * 512
    header = bytearray(data[:(data[0] - 1) * 512])
    struct.pack_into(e + "H", header, 16, data_block)
    body = data[original_start:]
    if point_only:
        points, analog, first, last = struct.unpack_from(e + "HHHH", data, 2)
        width = 4 if struct.unpack_from(e + "f", data, 12)[0] < 0 else 2
        frame_size = (points * 4 + analog) * width
        body = b"".join(body[i * frame_size:i * frame_size + points * 4 * width] for i in range(last - first + 1))
        struct.pack_into(e + "H", header, 18, subframes)
        struct.pack_into(e + "H", header, 4, 0)
    result = bytes(header) + bytes(metadata) + body
    return result + bytes((-len(result)) % 512)


def invoke(data, op="read"):
    request = dict(schema="moonc3d/1", op=op, hex=data.hex(), residual_scale=0.5)
    p = subprocess.run(["node", "-e", 'process.argv[2]=require("fs").readFileSync(0,"utf8");require(process.argv[1]);', str(CLI)],
                       input=json.dumps(request), capture_output=True, encoding="utf-8")
    response = json.loads(p.stdout)
    assert p.returncode == (1 if "error" in response else 0), (p.returncode, response)
    if "error" not in response:
        assert not p.stderr.strip(), p.stderr
    return response


def main():
    results, calls = [], 0
    for path in sorted((ROOT / "fixtures").glob("*.hex")):
        if path.stem not in {x + "-" + y for x in ("float", "integer", "unsigned") for y in ("intel", "mips")}:
            continue
        data = bytes.fromhex(path.read_text())
        e = endian(data)
        baseline = invoke(data)["result"]
        calls += 1
        # Known fixture physical values, not decoded by this mutation harness.
        assert baseline["frames"][0]["analog"] == [[1, 3], [2, 4]]
        bad = []
        for name in ("SCALE", "OFFSET", "GEN_SCALE"):
            bad.append(("missing-" + name, mutate(data, remove=[("ANALOG", name)])))
        for name, width in (("SCALE", 4), ("OFFSET", 2), ("GEN_SCALE", 4)):
            bad.append(("empty-" + name, mutate(data, {("ANALOG", name): number(e, [], width)})))
        for name, values, width in [
            ("SCALE", [1.0], 4), ("OFFSET", [0], 2),
            ("SCALE", [1, 1], 2), ("OFFSET", [0., 0.], 4),
            ("GEN_SCALE", [1], 2), ("GEN_SCALE", [1., 1.], 4),
            ("SCALE", [1., 0.], 4), ("GEN_SCALE", [0.], 4),
            ("SCALE", [math.nan, 1.], 4), ("SCALE", [1., math.inf], 4),
            ("GEN_SCALE", [math.nan], 4), ("GEN_SCALE", [math.inf], 4),
            ("USED", [0], 2), ("RATE", [100.], 4),
        ]:
            bad.append(("invalid-" + name + "-" + str(len(bad)), mutate(data, {("ANALOG", name): number(e, values, width)})))
        for name, b in bad:
            for op in OPS:
                response = invoke(b, op)
                calls += 1
                assert "error" in response and "result" not in response, (path.name, name, op, response)
            results.append(dict(fixture=path.stem, case=name, status="rejected"))
        # Legal zero-channel files ignore inactive analog settings, including
        # stale format/rate and NaN calibration, but retain real point data.
        inactive = {
            ("ANALOG", "USED"): number(e, [0], 2),
            ("ANALOG", "RATE"): number(e, [1000.]),
            ("ANALOG", "GEN_SCALE"): number(e, [math.nan]),
            ("ANALOG", "SCALE"): number(e, [math.nan, math.inf]),
            ("ANALOG", "BITS"): number(e, [0], 2),
        }
        for subframes in (0, 10):
            b = mutate(data, inactive, point_only=True, subframes=subframes)
            own = invoke(b)["result"]
            calls += 1
            assert own["analog_per_frame"] == 0 and own["analog_labels"] == []
            assert own["first_frame"] == baseline["first_frame"]
            assert len(own["frames"]) == len(baseline["frames"])
            for actual, expected in zip(own["frames"], baseline["frames"]):
                assert actual["points"] == expected["points"] and actual["analog"] == []
            for op in ("points_csv", "analog_csv", "rewrite"):
                response = invoke(b, op)
                calls += 1
                assert "error" not in response, response
                if op == "rewrite":
                    restored = invoke(bytes.fromhex(response["result"]["hex"]))["result"]
                    calls += 1
                    assert restored["frames"] == own["frames"] and restored["analog_per_frame"] == 0
            results.append(dict(fixture=path.stem, case="point-only-subframes-" + str(subframes), status="accepted"))
    assert len(results) == 132, len(results)
    print(json.dumps(dict(cases=results, cli_calls=calls, status="pass"), indent=2))


if __name__ == "__main__":
    main()
