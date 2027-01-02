import json
import os
import subprocess
from pathlib import Path

base = Path(__file__).resolve().parent
root = base.parent.parent
project = base / "watch"
(project / "src").mkdir(parents=True, exist_ok=True)
(project / "package.nupp").write_text('return Manifest(edition = 1, include = {"src"})\n')
(project / "src/writer.nupp").write_text(
    'export function write(path: string, text: string): nil\n'
    '    local f = assert(io.open(path, "wb"))\n'
    "    f:write(text)\n"
    "    f:close()\n"
    "end\n"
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
    "import watched",
    "import writer",
    "debug.reload.poll()",
    "print(watched.value())",
]
for updated in [second, version('return "bad"'), layout]:
    rows.extend(
        [
            f'writer.write("{path}", {json.dumps(updated)})',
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
