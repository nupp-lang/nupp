"""Compare a warmed standalone check with a fresh check after a field rename."""

import json
import os
import shutil
import subprocess
from pathlib import Path

base = Path(__file__).resolve().parent
root = base.parent.parent
project = base / "check-control"
project.mkdir()
shutil.copytree(base / "app/src", project / "src")
shutil.copyfile(base / "app/package.nupp", project / "package.nupp")
env = dict(
    os.environ,
    NUPP_CORE_AUTO_REBUILD="0",
    NUPP_CHECK_JOBS="4",
    NUPP_CACHE_HOME=str(base / "app-cache"),
)


def check(label):
    stem = base / "logs" / ("check-" + label)
    with (
        stem.with_suffix(".json").open("w") as out,
        stem.with_suffix(".time").open("w") as err,
    ):
        result = subprocess.run(
            ["/usr/bin/time", "-lp", str(root / "bin/nupp"), "check", "--json"],
            cwd=project,
            env=env,
            stdout=out,
            stderr=err,
            check=False,
        )
    data = json.loads(stem.with_suffix(".json").read_text())
    print(
        label, result.returncode, [d["code"] for d in data["diagnostics"]], flush=True
    )
    return result.returncode


assert check("baseline") == 0
provider = project / "src/provider.nupp"
old = provider.read_text()
new = old.replace("x: integer", "z: integer").replace("x = offset()", "z = offset()")
assert new != old
provider.write_text(new)
check("invalid-warm")
shutil.move(project / "build", base / "check-warm-state")
assert check("invalid-fresh") != 0
