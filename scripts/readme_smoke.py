#!/usr/bin/env python3
"""Compile and run the literal Chinese README quickstart against local source."""
import json
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent


def main():
    version = re.search(r'(?m)^version\s*=\s*"([^"]+)"', (ROOT / "moon.mod").read_text(encoding="utf-8")).group(1)
    if "moon add red6667/moonc3d@" + version not in (ROOT / "README.md").read_text(encoding="utf-8"):
        raise RuntimeError("README install version must match moon.mod")
    blocks = re.findall(r"```moonbit\n(.*?)```", (ROOT / "README.md").read_text(encoding="utf-8"), re.S)
    examples = [block for block in blocks if re.search(r"^fn main\b", block, re.M)]
    if len(examples) != 1:
        raise RuntimeError("README must contain exactly one complete MoonBit quickstart")
    with tempfile.TemporaryDirectory(prefix="moonc3d-readme-") as directory:
        workspace = Path(directory).resolve()
        if workspace.parent != Path(tempfile.gettempdir()).resolve():
            raise RuntimeError("Unexpected temporary workspace location")
        app = workspace / "consumer"
        app.mkdir()
        members = [ROOT.as_posix(), "consumer"]
        (workspace / "moon.work").write_text("members = " + json.dumps(members) + "\n", encoding="utf-8")
        (app / "moon.mod").write_text('name = "review/readme_consumer"\nversion = "0.0.1"\nimport { "red6667/moonc3d@' + version + '", }\n', encoding="utf-8")
        (app / "moon.pkg").write_text('import { "red6667/moonc3d", }\npkgtype(kind: "executable")\n', encoding="utf-8")
        (app / "main.mbt").write_text(examples[0], encoding="utf-8")
        subprocess.run(["moon", "check", "--target", "js", "--deny-warn"], cwd=workspace, check=True)
        result = subprocess.run(["moon", "run", "consumer", "--target", "js"], cwd=workspace, check=True, stdout=subprocess.PIPE, encoding="utf-8")
        if "heel" not in result.stdout or "1.5,-2,3,0.5,3" not in result.stdout:
            raise RuntimeError("README quickstart produced unexpected CSV")
        print(result.stdout, end="")
        print("Literal README quickstart: strict check and JS execution passed (local-source override).")


if __name__ == "__main__":
    main()
