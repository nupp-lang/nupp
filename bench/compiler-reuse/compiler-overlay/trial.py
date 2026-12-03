"""Measure a checker-module replacement against a native compiler rebuilt from the same edit."""

import hashlib
import json
import os
import shutil
import statistics
import subprocess
import sys
import time
from pathlib import Path

from generations import Generations

here = Path(__file__).resolve().parent
root = Path(os.environ.get("NUPP_BENCH_ROOT", here.parents[2])).resolve()
work, builder, prepared, fresh = (Path(p).resolve() for p in sys.argv[1:])
logs = work / "logs"
generations = Generations(work / "installed", prepared)
module = "src/nupp/compiler/check/unused.nupp"
source = root / module
original = subprocess.check_output(["git", "show", "HEAD:" + module], cwd=root).decode()
guard = 'if tok.text:sub(1, 1) == "_" then'
assert original.count(guard) == 1


def edit(prefix):
    return original.replace(
        guard,
        'if tok.text:sub(1, 1) == "_" or tok.text:sub(1, 6) == "' + prefix + '" then',
    )


reference = edit("probe_")
assert source.read_text() == reference
env = dict(
    os.environ,
    NUPP_COMPILER_ROOT=str(root),
    NUPP_RUNTIME="core",
    NUPP_CACHE_HOME=str(work / "trial-cache"),
    NUPP_CORE_CATALOG="1",
    NUPP_CHECK_JOBS="1",
)
env.pop("NUPP_BENCH_COMPILER_PATCH", None)
env.pop("NUPP_BENCH_CHUNK_OUT", None)


def settings(package, chunk=None, workers=1):
    command = [
        str(package / "runtime"),
        str(package / "compiler.bundle"),
        "/dev/null",
        "/dev/null",
    ]
    options = dict(
        env,
        NUPP_CORE_RUNTIME=command[0],
        NUPP_CORE_COMPILER=command[1],
        NUPP_CORE_CHUNK_CACHE=str(work / "cli-chunks"),
        NUPP_CHECK_JOBS=str(workers),
    )
    if chunk is not None:
        options["NUPP_BENCH_COMPILER_PATCH"] = str(chunk)
    return command, options


def invoke(package, args, cwd, chunk=None, workers=1):
    if package == prepared:
        package = generations.publish(chunk)
        chunk = package / "replacement.chunk" if chunk else None
    command, options = settings(package, chunk, workers)
    p = subprocess.run(
        command + args, cwd=cwd, env=options, capture_output=True, check=False
    )
    return p.returncode, p.stdout, p.stderr


def save(name, data):
    (logs / (name + ".json")).write_text(json.dumps(data, indent=2) + "\n")


def setup_project(cwd, files):
    (cwd / "src").mkdir(parents=True)
    (cwd / "nupp.lua").write_text('return {include = {"src"}}\n')
    for name, text in files.items():
        (cwd / "src" / (name + ".nupp")).write_text(text)


def check(package, cwd, chunk=None, workers=1):
    rc, out, err = invoke(
        package, ["check", "--deny", "unused-binding", "--json"], cwd, chunk, workers
    )
    if not out:
        raise RuntimeError(err.decode())
    data = json.loads(out)
    assert data["ok"] == (rc == 0), (rc, err, data)
    return {
        "status": rc,
        "diagnostics": data["diagnostics"],
        "timing": data.get("timing", {}),
    }


def semantics(record):
    return {key: record[key] for key in ("status", "diagnostics")}


def verify(record, excluded):
    messages = sorted(d["message"] for d in record["diagnostics"])
    assert messages == sorted(
        "nothing uses " + n + "result" for n in names if n != excluded
    ), messages


def emit(service, path):
    service.stdin.write(str(path) + "\n")
    service.stdin.flush()
    response = service.stdout.readline().strip()
    if not response:
        raise RuntimeError("module compiler stopped; see service.err")
    return response


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


names = ["probe_", "draft_", "spare_", "other_"]
sample = {
    "main": "".join(f"local {name}result = 42\n" for name in names) + "print(11)\n"
}
cases = work / "cases"
cases.mkdir()
result = {
    "resident": [],
    "cold": [],
    "preparation": {},
    "controls": {},
    "units": "seconds",
}
command, options = settings(builder)
emitter = command + ["run", str(here / "emit.lua")]
resident = None
active = work / "active.chunk"
try:
    for kind, package, prefix in [
        ("base", builder, None),
        ("prepared", prepared, None),
        ("fresh", fresh, "probe_"),
    ]:
        test = cases / kind
        setup_project(test, sample)
        t = time.monotonic()
        checked = check(package, test)
        checked["launchSeconds"] = time.monotonic() - t
        verify(checked, prefix)
        result["controls"][kind] = checked

    # Two independent invocations include starting the emitter and the resulting compiler.
    for i, context in enumerate([root, root, work / "scoped", work / "scoped"]):
        test = cases / f"cold-{i}"
        setup_project(test, sample)
        source.write_text(original)
        t = time.monotonic()
        source.write_text(reference)
        p = subprocess.run(
            emitter,
            cwd=context,
            env=options | {"NUPP_BENCH_CHUNK_OUT": str(active)},
            capture_output=True,
            check=False,
        )
        assert p.returncode == 0, p.stderr
        t1 = time.monotonic()
        checked = check(prepared, test, active)
        t2 = time.monotonic()
        assert semantics(checked) == semantics(result["controls"]["fresh"])
        result["cold"].append(
            {
                "context": "full" if context == root else "ten-file projection",
                "sha256": sha(active),
                "total": t2 - t,
                "emit": t1 - t,
                "launch": t2 - t1,
            }
        )
        print("cold", i, result["cold"][-1], flush=True)

    assert len({row["sha256"] for row in result["cold"]}) == 1
    # Seed the resident compiler with the original module, then use different edits.
    source.write_text(original)
    service_log = (logs / "service.err").open("w")
    t = time.monotonic()
    resident = subprocess.Popen(
        emitter,
        cwd=root,
        env=options,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=service_log,
        text=True,
    )
    assert resident.stdout.readline().strip() == "ready"
    t1 = time.monotonic()
    assert emit(resident, active) == "done"
    result["preparation"] = {"start": t1 - t, "initialModule": time.monotonic() - t1}
    for i, prefix in enumerate(["probe_", "draft_", "spare_", "other_", "probe_"]):
        test = cases / f"resident-{i}"
        setup_project(test, sample)
        t = time.monotonic()
        source.write_text(edit(prefix))
        assert emit(resident, active) == "done"
        t1 = time.monotonic()
        checked = check(prepared, test, active)
        t2 = time.monotonic()
        verify(checked, prefix)
        if prefix == "probe_":
            assert semantics(checked) == semantics(result["controls"]["fresh"])
        result["resident"].append(
            {
                "prefix": prefix,
                "total": t2 - t,
                "emit": t1 - t,
                "launch": t2 - t1,
                "sha256": sha(active),
                "bytes": active.stat().st_size,
            }
        )
        print("resident", i, result["resident"][-1], flush=True)

    digest = sha(active)
    source.write_text(reference.replace("return ops", "return +"))
    refusal = emit(resident, active)
    assert refusal.startswith("refused ") and sha(active) == digest, refusal
    source.write_text(reference)
    assert emit(resident, active) == "done" and sha(active) == digest
    result["controls"]["failedEdit"] = {
        "refusal": refusal,
        "previousChunkPreserved": True,
    }

    # Same project cache, so the test exposes any failure to invalidate old diagnostics.
    warm = cases / "warm"
    setup_project(warm, sample)
    first = check(prepared, warm)
    old_id = generations.publish()
    unversioned = check(old_id, warm, active)
    after = check(prepared, warm, active)
    same = check(prepared, warm, active)
    assert semantics(after) == semantics(result["controls"]["fresh"])
    assert semantics(same) == semantics(after)
    result["controls"]["sharedProjectCache"] = {
        "before": first,
        "unversioned": unversioned,
        "repeat": same,
        "after": after,
        "agreesWithFresh": semantics(after) == semantics(result["controls"]["fresh"]),
    }

    # A successful check cached by the overlay must also be rejected by the base.
    reverse = cases / "reverse"
    setup_project(reverse, {"main": "local probe_result = 42\nprint(11)\n"})
    accepted = check(prepared, reverse, active)
    cached = check(prepared, reverse, active)
    rejected = check(prepared, reverse)
    assert accepted["status"] == cached["status"] == 0 and rejected["status"] == 1
    result["controls"]["reverse"] = {
        "patched": accepted,
        "repeat": cached,
        "base": rejected,
    }
    # Multiple clean modules force the worker entry point to run the checker too.
    multi = {"main": "print(1)\n"}
    for i in range(5):
        multi[f"library{i}"] = (
            f"module library{i}\nlocal probe_result = 42\nexport const value = {i}\n"
        )
    p = cases / "parallel"
    setup_project(p, multi)
    baseline = check(prepared, p, workers=4)
    shutil.move(p / "build", cases / "parallel-old-cache")
    patched = check(prepared, p, active, workers=4)
    shutil.move(p / "build", cases / "parallel-overlay-cache")
    oracle = check(fresh, p, workers=4)
    assert baseline["status"] == 1 and len(baseline["diagnostics"]) == 5
    assert patched["status"] == 0 and semantics(patched) == semantics(oracle)
    assert patched["timing"]["parallel"]["workers"] > 1, patched
    result["controls"]["parallel"] = {
        "baseline": baseline,
        "patched": patched,
        "fresh": oracle,
    }

    valid = cases / "valid"
    setup_project(
        valid,
        {
            "main": "local function double(x: integer): integer\n    return x * 2\nend\nprint(double(21))\n"
        },
    )
    for args in (["bc", "--json", "src/main.nupp"], ["run", "src/main.nupp"]):
        candidate = invoke(prepared, args, valid, active)
        golden = invoke(fresh, args, valid)
        assert candidate == golden and candidate[0] == 0, (candidate, golden)
        if args[0] == "run":
            assert candidate[1].strip() == b"42"
        result["controls"][args[0]] = {
            "stdoutSha256": hashlib.sha256(candidate[1]).hexdigest(),
            "bytes": len(candidate[1]),
        }
    result["medianSeconds"] = statistics.median(
        row["total"] for row in result["resident"]
    )
    active_generation = generations.publish(active)
    (work / "generation").write_text(str(active_generation))
    save("trial", result)
finally:
    source.write_text(reference)
    if resident:
        resident.stdin.close()
        resident.wait(timeout=30)
        service_log.close()
    save("progress", result)
