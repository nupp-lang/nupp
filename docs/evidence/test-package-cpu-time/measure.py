#!/usr/bin/env python3
"""Time each test package's suites as one ordinary `nupp test` run.

A package is a directory under `tests/` and the suites directly in it. Each
package runs once, fresh, as its own `./bin/nupp test` process, and the
script records the CPU time (user plus system) of that process and every
process it started, and the wall time, separately.

    python3 docs/evidence/test-package-cpu-time/measure.py OUT.json [JOBS]

Run it from the top of a checkout whose compiler is already built, on a quiet
machine. It writes OUT.json as it goes, so a stopped run keeps what it has,
and a rerun on the same revision skips the packages already measured.
"""
import json
import os
import platform
import resource
import subprocess
import sys
import time

out_path = sys.argv[1]
jobs = sys.argv[2] if len(sys.argv) > 2 else "6"

listed = subprocess.run(
    ["./bin/nupp", "test", "--scope=all", "--list-suites"],
    capture_output=True, text=True, check=True,
).stdout.split()
listed = {name for name in listed if name.endswith("test")}

files = subprocess.run(["git", "ls-files", "tests"], capture_output=True, text=True, check=True).stdout.split()
packages = {}
for path in files:
    directory, _, base = path.rpartition("/")
    stem, _, extension = base.rpartition(".")
    if extension in ("lua", "nupp") and stem in listed:
        packages.setdefault(directory, set()).add(stem)

record = {
    "revision": subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip(),
    "machine": platform.platform(),
    "jobs": jobs,
    "packages": {},
}
if os.path.exists(out_path):
    with open(out_path) as file:
        kept = json.load(file)
    if kept.get("revision") == record["revision"]:
        record["packages"] = kept.get("packages", {})
for directory in sorted(packages):
    if directory in record["packages"]:
        continue
    suites = sorted(packages[directory])
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    start = time.monotonic()
    done = subprocess.run(
        ["./bin/nupp", "test", "--scope=all", "--fresh", f"--jobs={jobs}", *suites],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    wall = time.monotonic() - start
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    cpu = (after.ru_utime - before.ru_utime) + (after.ru_stime - before.ru_stime)
    record["packages"][directory] = {
        "suites": len(suites),
        "cpu_seconds": round(cpu, 1),
        "wall_seconds": round(wall, 1),
        "exit": done.returncode,
    }
    print(f"{directory}\t{len(suites)}\t{cpu:.1f}\t{wall:.1f}\t{done.returncode}", flush=True)
    with open(out_path, "w") as file:
        json.dump(record, file, indent=2)
