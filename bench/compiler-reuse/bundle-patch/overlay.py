"""Measure a fresh native process starting with one whole compiled module replaced."""

import hashlib
import json
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

scripts = Path(__file__).resolve().parent
cli = scripts.parents[2] / "bin/nupp"
trial = Path(sys.argv[1]).resolve()
logs = trial / "logs"
modules = trial / "project-env"
project = trial / "modules-src"
loader = trial / "overlay-src"
empty = trial / "no-sources"
empty.mkdir(exist_ok=True)
env = dict(
    os.environ,
    NUPP_CORE_AUTO_REBUILD="0",
    NUPP_CACHE_HOME=str(trial / "store"),
    NUPP_CORE_BUILD_JOBS="4",
    NUPP_CHECK_JOBS="4",
    NUPP_NATIVE_JOBS="4",
)


def call(*args, cwd, extra=None, check=True):
    p = subprocess.run(
        args, check=False, cwd=cwd, env=env | (extra or {}), capture_output=True
    )
    if check and p.returncode:
        raise RuntimeError(f"{args}: {p.stdout.decode()} {p.stderr.decode()}")
    return p


def save(name, value):
    (logs / (name + ".json")).write_text(json.dumps(value, indent=2) + "\n")


def fingerprint(files):
    rows = [(k, hashlib.sha256(p.read_bytes()).hexdigest()) for k, p in files]
    return hashlib.sha256(json.dumps(sorted(rows)).encode()).hexdigest()


if not project.exists():
    shutil.copytree(scripts / "fixture", project)
if not modules.exists():
    modules.mkdir()
    call(
        cli,
        "run",
        scripts / "seed.lua",
        cwd=project,
        extra={"PATCH_BASE": str(modules)},
    )
if not (loader / "build/demo").exists():
    (loader / "src").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(scripts / "loader.nupp", loader / "src/main.nupp")
    shutil.copyfile(project / "nupp.lua", loader / "nupp.lua")
    built = call(cli, "build", "--json", cwd=loader)
    save("loader-build", json.loads(built.stdout))
launcher = loader / "build/demo"
base_files = [
    (str(p.relative_to(loader)), p)
    for p in sorted((loader / "build/demo.core").rglob("*"))
    if p.is_file()
]
base_files += [("launcher", launcher)] + [(p.name, p) for p in modules.glob("*.chunk")]
baseline = fingerprint(base_files)


def launch(delta=None):
    extra = {"PATCH_BASE": str(modules)}
    if delta is not None:
        manifest = json.loads(delta.read_text())
        if manifest["base"] != fingerprint(base_files):
            raise ValueError("base mismatch")
        chunk = delta.with_suffix(".chunk")
        if (
            manifest["module"] != "provider"
            or hashlib.sha256(chunk.read_bytes()).hexdigest() != manifest["sha256"]
        ):
            raise ValueError("module mismatch")
        extra["PATCH_PROVIDER"] = str(chunk)
    return call(launcher, cwd=empty, extra=extra).stdout.decode().strip()


src = project / "src/provider.nupp"
original = src.read_text()
before, rest = original.split("local function offset(): integer\n")
_, after = rest.split("\nend\n", 1)
prefix = before + "local function offset(): integer\n"
suffix = "\nend\n" + after
unchanged = [
    (str(p.relative_to(project)), p)
    for p in [project / "nupp.lua", *sorted((project / "src").glob("*"))]
    if p != src
]
initial_inputs = fingerprint(unchanged)
assert launch() == "3"


def copy_inputs(target):
    shutil.copyfile(project / "nupp.lua", target / "nupp.lua")
    shutil.copytree(project / "src", target / "src")


def fresh_fallback():
    with tempfile.TemporaryDirectory(dir=trial) as tmp:
        target = Path(tmp)
        copy_inputs(target)
        build = call(cli, "build", "--json", cwd=target)
        save("layout-fallback-build", json.loads(build.stdout))
        return call(target / "build/demo", cwd=empty).stdout.decode().strip()


def measure(label, new_text):
    start = time.monotonic()
    src.write_text(new_text)
    # Copy only sources and config to force a fresh check against the edited provider.
    with tempfile.TemporaryDirectory(dir=trial) as temp:
        check_dir = Path(temp)
        copy_inputs(check_dir)
        p = call(cli, "check", "--json", cwd=check_dir, check=False)
        checked = json.loads(p.stdout)
        assert checked["ok"] == (p.returncode == 0)
        if not checked["ok"]:
            return {
                "diagnostics": checked["diagnostics"],
                "seconds": time.monotonic() - start,
            }
    checked_at = time.monotonic()
    # Only this fixture's private function body may differ.
    if (
        not new_text.startswith(prefix)
        or not new_text.endswith(suffix)
        or fingerprint(unchanged) != initial_inputs
    ):
        output = fresh_fallback()
        return {
            "output": output,
            "fallback": "edit exceeds private-body scope",
            "seconds": time.monotonic() - start,
        }
    chunk = trial / (label + ".chunk")
    with tempfile.TemporaryDirectory(dir=trial) as out:
        call(
            cli,
            "run",
            scripts / "seed.lua",
            cwd=project,
            extra={"PATCH_SINGLE": "provider", "PATCH_BASE": out},
        )
        (Path(out) / "provider.chunk").rename(chunk)
    compiled_at = time.monotonic()
    delta = chunk.with_suffix(".patch")
    delta.write_text(
        json.dumps(
            {
                "base": baseline,
                "module": "provider",
                "sha256": hashlib.sha256(chunk.read_bytes()).hexdigest(),
            }
        )
    )
    output = launch(delta)
    end = time.monotonic()
    return {
        "output": output,
        "seconds": end - start,
        "checkerSeconds": checked_at - start,
        "moduleCompilerSeconds": compiled_at - checked_at,
        "startSeconds": end - compiled_at,
        "chunkBytes": chunk.stat().st_size,
        "manifestBytes": delta.stat().st_size,
    }


if sys.argv[2:] == ["sweep"]:
    rows = {}
    try:
        for value in (5, 11, 13):
            label = f"module-{value}"
            rows[label] = measure(
                label, original.replace("return 3", f"return {value}")
            )
            assert rows[label]["output"] == str(value)
        assert launch() == "3"
        save("distinct-edits", rows)
    finally:
        src.write_text(original)
    sys.exit(0)

if sys.argv[2:] == ["layout"]:
    try:
        reordered = original.replace(
            "    x: integer\n    y: integer", "    y: integer\n    x: integer"
        )
        assert reordered != original
        fallback = measure("public-layout", reordered)
        assert fallback["output"] == "3" and "fallback" in fallback
        assert not (trial / "public-layout.patch").exists()
        assert launch() == "3" and fingerprint(base_files) == baseline
        save("layout-result", fallback)
    finally:
        src.write_text(original)
    sys.exit(0)

results = {}
try:
    for i in range(3):
        label = f"module-seven-{i + 1}"
        results[label] = measure(label, original.replace("return 3", "return 7"))
        assert results[label]["output"] == "7"
        print(label, results[label], flush=True)
    loop = (
        prefix
        + "    local sum: integer = 0\n    for i = 1, 4 do\n        sum += i\n    end\n    return sum"
        + suffix
    )
    results["module-loop"] = measure("module-loop", loop)
    assert results["module-loop"]["output"] == "10"
    print("module-loop", results["module-loop"], flush=True)
    invalid = original.replace("x: integer", "z: integer").replace(
        "x = offset()", "z = offset()"
    )
    results["module-invalid"] = measure("module-invalid", invalid)
    assert not (trial / "module-invalid.patch").exists()
    with tempfile.TemporaryDirectory(dir=trial) as tmp:
        oracle_dir = Path(tmp)
        shutil.copytree(project / "src", oracle_dir / "src")
        shutil.copyfile(project / "nupp.lua", oracle_dir / "nupp.lua")
        refused = call(cli, "build", "--json", cwd=oracle_dir, check=False)
        assert refused.returncode == 1
        independent = json.loads(refused.stdout)["diagnostics"]
        assert independent == results["module-invalid"]["diagnostics"]
        assert len(independent) == 1 and independent[0]["code"] == "NUPP2004"
        assert independent[0]["file"] == "src/reader.nupp"
    assert launch() == "3" and launch(trial / "module-loop.patch") == "10"
    wrong = trial / "wrong.patch"
    wrong.write_text(json.dumps({"base": "wrong"}))
    try:
        launch(wrong)
    except ValueError as error:
        assert str(error) == "base mismatch"
    else:
        raise AssertionError("wrong generation accepted")
    src.write_text(loop)
    compiler_scratch = project / "build"
    if compiler_scratch.exists():
        compiler_scratch.rename(trial / "pre-oracle-project-state")
    start = time.monotonic()
    oracle = call(cli, "build", "--json", cwd=project)
    output = call(project / "build/demo", cwd=empty).stdout.decode().strip()
    results["loop-fresh-build"] = {
        "seconds": time.monotonic() - start,
        "output": output,
    }
    assert output == results["module-loop"]["output"]
    save("loop-fresh-build", json.loads(oracle.stdout))
    assert fingerprint(base_files) == baseline
    save(
        "overlay-results",
        {
            "base": baseline,
            "runs": results,
            "medianSeconds": statistics.median(
                results[f"module-seven-{i + 1}"]["seconds"] for i in range(3)
            ),
        },
    )
finally:
    save("overlay-progress", results)
    src.write_text(original)
