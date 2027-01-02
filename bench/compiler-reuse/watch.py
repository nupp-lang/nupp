import json
import os
import subprocess
from pathlib import Path

base = Path(__file__).resolve().parent
root = base.parent.parent
project = base / "watch"
(project / "src").mkdir(parents=True, exist_ok=True)
(project / "package.nupp").write_text('return Manifest(edition = 1, include = {"src"})\n')
(project / "writer.lua").write_text(
    'return function(path, text) local f = assert(io.open(path, "wb")) f:write(text) f:close() end\n'
)


def version(ending):
    return (
        "local M = {}\nfunction M.value(): integer\n    " + ending + "\nend\nreturn M\n"
    )


first, second = version("return 1"), version("return 2")
layout = "local marker: integer = 1\n" + version("return 3")
path = "src/watched.nupp"
(project / path).write_text(first)
rows = [
    'local watched = require("watched")',
    'local write = require("writer")',
    "debug.reload.poll()",
    "print(watched.value())",
]
for updated in [second, version('return "bad"'), layout]:
    rows.extend(
        [
            f'write("{path}", {json.dumps(updated)})',
            "print(debug.reload.poll().kind, watched.value())",
        ]
    )
(project / "main.nupp").write_text("\n".join(rows) + "\n")
cmd = [str(root / "bin/nupp"), "run", "--watch", "main.nupp"]
result = subprocess.run(
    cmd,
    cwd=project,
    check=False,
    capture_output=True,
    text=True,
    timeout=240,
    env=dict(os.environ, NUPP_CORE_AUTO_REBUILD="0"),
)
(base / "logs/watch.log").write_text(result.stdout + result.stderr)
print(result.returncode, result.stdout, result.stderr, flush=True)
assert result.returncode == 0 and result.stdout.split() == [
    "1",
    "prepared",
    "2",
    "diagnostics",
    "2",
    "restart-required",
    "2",
]
