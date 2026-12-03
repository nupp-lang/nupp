"""Run in a new directory with an app/{nupp.lua,src} copy of the three-module fixture."""

import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from patch import Unsupported, apply, create, digest, expect

scripts = Path(__file__).resolve().parent
root = scripts.parents[2]
trial = Path(sys.argv[1]).resolve()
app = trial / "app"
logs = trial / "logs"
logs.mkdir(exist_ok=True)
env = dict(
    os.environ,
    NUPP_CORE_AUTO_REBUILD="0",
    NUPP_CHECK_JOBS="4",
    NUPP_NATIVE_JOBS="4",
    NUPP_CORE_BUILD_JOBS="4",
    NUPP_CACHE_HOME=str(trial / "store"),
)
cli = root / "bin/nupp"
source = "src/provider.nupp"
provider = app / source
starting = provider.read_text()
expect(
    "return 3" in starting and "    x: integer" in starting,
    "start with the original three-module fixture",
)


def report(label, data):
    (logs / (label + ".json")).write_text(json.dumps(data, indent=2) + "\n")


def command(*args, cwd=app, extra=None, check=True):
    return subprocess.run(
        args, cwd=cwd, env=env | (extra or {}), check=check, capture_output=True
    )


def regular(label):
    start = time.monotonic()
    built = command(cli, "build", "--json", check=False)
    data = json.loads(built.stdout)
    report(label + "-build", data)
    if built.returncode:
        return {"diagnostics": data["diagnostics"], "seconds": time.monotonic() - start}
    output = command(app / "build/demo").stdout.decode().strip()
    (bundle,) = [app / name for name in data["written"] if name.endswith(".bundle")]
    return {
        "seconds": time.monotonic() - start,
        "output": output,
        "bundle": str(bundle),
        "sha256": digest(bundle.read_bytes()),
    }


def compile_module(path):
    command(
        cli,
        "run",
        scripts / "emit.lua",
        extra={"PATCH_SOURCE": source, "PATCH_OUT": str(path)},
    )
    return path.read_bytes()


def clean_check():
    # The warm checker in this revision can miss an importer after a field rename.
    with tempfile.TemporaryDirectory(dir=trial) as name:
        project = Path(name)
        shutil.copytree(app / "src", project / "src")
        shutil.copyfile(app / "nupp.lua", project / "nupp.lua")
        checked = command(cli, "check", "--json", cwd=project, check=False)
        data = json.loads(checked.stdout)
        expect(data["ok"] == (checked.returncode == 0), "checker exit status disagrees")
        return data


def manifest():
    return {
        str(path.relative_to(app)): digest(path.read_bytes())
        for path in sorted([app / "nupp.lua", *app.glob("src/**/*")])
        if path.is_file()
    }


if (logs / "base.json").is_file() and (logs / "base.stdout").is_file():
    first = json.loads((logs / "base.json").read_text())
    (base_file,) = [app / p for p in first["written"] if p.endswith(".bundle")]
    assert (logs / "base.stdout").read_text().strip() == "3"
else:
    receipt = regular("base")
    assert receipt["output"] == "3"
    base_file = Path(receipt["bundle"])
base_dir = trial / "base"
shutil.copytree(base_file.parent, base_dir, symlinks=True)
base_file = base_dir / base_file.name
expected_base = digest(base_file.read_bytes())
original_sources = manifest()
old_chunk = compile_module(trial / "base.chunk")
working = trial / "candidate"
working.mkdir()
(working / "lib").symlink_to(base_dir / "lib", target_is_directory=True)


def attempt(label):
    started = time.monotonic()
    checked = clean_check()
    checked_at = time.monotonic()
    if not checked["ok"]:
        return {"diagnostics": checked["diagnostics"], "seconds": checked_at - started}
    try:
        current = manifest()
        expect(
            current.keys() == original_sources.keys()
            and all(
                current[k] == h for k, h in original_sources.items() if k != source
            ),
            "project inputs changed",
        )
        # This experiment admits a private, no-argument leaf returning an integer literal.
        old_lines = starting.splitlines(keepends=True)
        new_lines = provider.read_text().splitlines(keepends=True)
        expect(len(old_lines) == len(new_lines), "source structure changed")
        changed = [i for i, (a, b) in enumerate(zip(old_lines, new_lines)) if a != b]
        expect(len(changed) == 1, "more than a private literal changed")
        i = changed[0]
        expect(
            i > 0
            and i + 1 < len(old_lines)
            and re.fullmatch(r"local function \w+\(\): integer\n", old_lines[i - 1])
            and old_lines[i + 1] == "end\n"
            and all(
                re.fullmatch(r"    return -?\d+\n", line)
                for line in (old_lines[i], new_lines[i])
            ),
            "unsupported source change",
        )
        new_chunk = compile_module(trial / "replacement.chunk")
        compiled_at = time.monotonic()
        base = base_file.read_bytes()
        expect(digest(base) == expected_base, "base changed since compilation")
        patch = create(base, old_chunk, new_chunk, source, i, i + 2)
        sidecar = trial / (label + ".patch")
        sidecar.write_text(json.dumps(patch, separators=(",", ":")))
        out = working / "demo.bundle"
        apply(base_file, json.loads(sidecar.read_text()), out)
        applied_at = time.monotonic()
        output = (
            command(base_dir / "runtime", out, "/dev/null", "/dev/null")
            .stdout.decode()
            .strip()
        )
        return {
            "seconds": time.monotonic() - started,
            "checkSeconds": checked_at - started,
            "compileModuleSeconds": compiled_at - checked_at,
            "patchSeconds": applied_at - compiled_at,
            "patchBytes": sidecar.stat().st_size,
            "moduleBytes": len(new_chunk),
            "output": output,
            "sha256": digest(out.read_bytes()),
        }
    except Unsupported as error:
        return regular(label) | {
            "fallback": str(error),
            "seconds": time.monotonic() - started,
        }


rows = {}
try:
    private = starting.replace("return 3", "return 7")
    provider.write_text(private)
    # Each new process uses the same immutable base; no candidate receives the fresh target.
    for i in range(5):
        label = f"private-{i + 1}"
        rows[label] = attempt(label)
        assert rows[label]["output"] == "7" and "fallback" not in rows[label], rows[
            label
        ]
        print(label, rows[label]["seconds"], flush=True)
    warm = rows["ordinary-warm"] = regular("ordinary-warm")
    shutil.move(app / "build", trial / "warm-build")
    fresh = rows["ordinary-fresh"] = regular("ordinary-fresh")
    assert all(
        row["output"] == "7" and row["sha256"] == fresh["sha256"]
        for row in rows.values()
    )
    retained = working / "demo.bundle"
    wrong = json.loads((trial / "private-1.patch").read_text())
    try:
        apply(retained, wrong, working / "wrong.bundle")
    except Unsupported as e:
        assert str(e) == "wrong base bundle"
    else:
        raise AssertionError("accepted wrong base")
    assert not (working / "wrong.bundle").exists()
    provider.write_text(
        private.replace("x: integer", "z: integer").replace(
            "x = offset()", "z = offset()"
        )
    )
    invalid = rows["invalid"] = attempt("invalid")
    shutil.move(app / "build", trial / "fresh-build")
    oracle = rows["invalid-fresh"] = regular("invalid-fresh")
    assert invalid["diagnostics"] == oracle["diagnostics"]
    (diagnostic,) = invalid["diagnostics"]
    assert diagnostic["code"] == "NUPP2004" and diagnostic["file"].endswith(
        "reader.nupp"
    )
    assert (
        not (trial / "invalid.patch").exists()
        and digest(retained.read_bytes()) == fresh["sha256"]
    )
    # Exercise a valid edit outside the prototype's shape as well.
    provider.write_text(private.replace("return 7", "return 6 + 2"))
    fallback = rows["valid-fallback"] = attempt("valid-fallback")
    assert fallback["output"] == "8" and "fallback" in fallback
    assert (
        command(
            base_dir / "runtime", base_file, "/dev/null", "/dev/null"
        ).stdout.strip()
        == b"3"
    )
    assert digest(base_file.read_bytes()) == expected_base
    median = statistics.median(rows[f"private-{i + 1}"]["seconds"] for i in range(5))
    report(
        "results",
        {"baseSha256": expected_base, "privateMedianSeconds": median, "runs": rows},
    )
    print(
        "private median",
        median,
        "ordinary warm",
        warm["seconds"],
        "ordinary fresh",
        fresh["seconds"],
        flush=True,
    )
finally:
    report("progress", rows)
    provider.write_text(starting)
