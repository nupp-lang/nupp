"""Run the normal binary build in a small project with an imported provider."""

import hashlib
import json
import os
import shutil
import subprocess
import time
from pathlib import Path

base = Path(__file__).resolve().parent
root = base.parent.parent
app = base / "app"
src = app / "src"
src.mkdir(parents=True, exist_ok=True)
logs = base / "logs"
env = dict(
    os.environ,
    NUPP_CORE_AUTO_REBUILD="0",
    NUPP_CORE_BUILD_JOBS="4",
    NUPP_NATIVE_JOBS="4",
    NUPP_CHECK_JOBS="4",
    NUPP_CACHE_HOME=str(base / "app-cache"),
)
Path(env["NUPP_CACHE_HOME"]).mkdir(exist_ok=True)
(app / "nupp.lua").write_text(
    'return {include = {"src"}, build = {kind = "binary", stub = "nupp", entries = {"src/main.nupp"}, output = "build/demo"}}\n'
)
(src / "main.nupp").write_text(
    'local reader = require("reader")\nprint(reader.value())\n'
)
(src / "reader.nupp").write_text(
    'module reader\n\nlocal provider = require("provider")\n\nexport function value(): integer\n    return provider.point().x\nend\n'
)
provider = src / "provider.nupp"
original = """module provider

export record Point
    x: integer
    y: integer
end

local function offset(): integer
    return 3
end

export function point(): Point
    return Point(x = offset(), y = 9)
end
"""


def build(label, expect=None, bad=False):
    with (
        (logs / ("app-" + label + ".json")).open("w") as out,
        (logs / ("app-" + label + ".time")).open("w") as err,
    ):
        t = time.monotonic()
        p = subprocess.run(
            ["/usr/bin/time", "-lp", str(root / "bin/nupp"), "build", "--json"],
            env=env,
            cwd=app,
            check=False,
            stdout=out,
            stderr=err,
        )
        print(label, round(time.monotonic() - t, 2), p.returncode, flush=True)
    if bad:
        assert p.returncode, "stale importer accepted invalid interface"
        data = json.loads((logs / ("app-" + label + ".json")).read_text())
        assert any(
            "reader" in str(d) and 'no field "x"' in d["message"]
            for d in data["diagnostics"]
        ), data
        return
    assert p.returncode == 0
    proc = subprocess.run(
        [str(app / "build/demo")], cwd=app, env=env, capture_output=True, check=True
    )
    assert proc.stdout.decode().strip() == str(expect), proc
    result = json.loads((logs / ("app-" + label + ".json")).read_text())
    bundles = [path for path in result["written"] if path.endswith(".bundle")]
    assert len(bundles) == 1
    sums = {bundles[0]: hashlib.sha256((app / bundles[0]).read_bytes()).hexdigest()}
    (logs / ("app-" + label + ".receipt")).write_text(
        json.dumps({"output": proc.stdout.decode(), "bundles": sums})
    )
    return sums


provider.write_text(original)
cold = build("cold", 3)
assert build("noop", 3) == cold
provider.write_text(original.replace("return 3", "return 7"))
body = build("body", 7)
assert body != cold
layout = original.replace(
    "    x: integer\n    y: integer", "    y: integer\n    x: integer"
)
provider.write_text(layout)
changed = build("layout", 3)
shutil.move(app / "build", base / "app-warm-output")
assert build("layout-fresh", 3) == changed
provider.write_text(
    layout.replace("x: integer", "z: integer").replace("x = offset()", "z = offset()")
)
build("invalid", bad=True)
shutil.move(app / "build", base / "app-layout-fresh-output")
build("invalid-fresh", bad=True)
provider.write_text(original.replace("return 3", "return 7"))
if (app / "build").exists():
    shutil.move(app / "build", base / "app-invalid-output")
assert build("body-fresh", 7) == body
