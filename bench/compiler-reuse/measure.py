"""Measure one core self-build and keep its compiler trace and sampled footprint."""

import collections
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

base = Path(__file__).resolve().parent
root = Path.cwd()
label, cache, *extra = sys.argv[1:]
logs = base / "logs"
out = base / "runs" / label
builder = (base / "builder").read_text().strip()
pkg = Path(builder)
if label in ("retained-body", "retained-layout"):
    # Each edit starts with the same baseline piece/catalog records.
    snapshot = cache + "-" + label
    subprocess.run(["cp", "-cRp", str(base / cache), str(base / snapshot)], check=True)
    cache = snapshot
env = dict(
    os.environ,
    NUPP_CACHE_HOME=str(base / cache),
    NUPP_CORE_BUILD_JOBS="4",
    NUPP_NATIVE_JOBS="4",
    NUPP_CHECK_JOBS="4",
    NUPP_PARALLEL_CHECK_TRACE="1",
)
for setting in extra:
    k, v = setting.split("=", 1)
    env[k] = v
Path(env["NUPP_CACHE_HOME"]).mkdir(exist_ok=True)


def cache_stats():
    totals = collections.defaultdict(lambda: [0, 0])
    for path in Path(env["NUPP_CACHE_HOME"]).rglob("*"):
        if path.is_file():
            pair = totals[path.suffix or "(no suffix)"]
            pair[0] += 1
            pair[1] += path.stat().st_size
    return dict(totals)


cmd = [
    "/usr/bin/time",
    "-lp",
    "sh",
    "scripts/core-self-build",
    "core",
    str(pkg / "runtime"),
    str(pkg / "compiler.bundle"),
    str(out),
]
launcher = label == "cold"
if launcher:
    cmd = ["/usr/bin/time", "-lp", "sh", "scripts/core-cli", "build"]
    env.update(
        NUPP_CORE_CLI_STORE=str(base / "generations"), NUPP_CORE_SECOND_STAGE="0"
    )
info = {
    "cwd": str(root),
    "command": cmd,
    "env": {k: v for k, v in env.items() if k.startswith("NUPP_")},
    "before": cache_stats(),
}
print(label, root, flush=True)
start = time.monotonic()
objects = {}
object_hashes = {}
source_hashes = {}
source_files = {}
phases = {}
store_changes = []
last_count = None
next_count = 0.0
with (
    (logs / (label + ".log")).open("w") as log,
    (logs / (label + ".tsv")).open("w") as samples,
):
    print("seconds\trssKiB\tCPUpercent\tworkers\tworkerCPUpercent\tclang", file=samples)
    child = subprocess.Popen(cmd, env=env, stdout=log, stderr=subprocess.STDOUT)
    while child.poll() is None:
        elapsed = time.monotonic() - start
        if elapsed >= next_count:
            directory = Path(env["NUPP_CACHE_HOME"]) / "pieces"
            counts = (
                dict(
                    collections.Counter(
                        Path(name).suffix for name in os.listdir(directory)
                    )
                )
                if directory.is_dir()
                else {}
            )
            if counts != last_count:
                store_changes.append([round(elapsed, 2), counts])
                last_count = counts
            next_count = elapsed + 5
        # A sandbox can refuse ps, ps can fail, or it can be missing. The
        # run then keeps only the build's own rusage from /usr/bin/time and
        # the compiler's trace lines.
        try:
            rows = subprocess.check_output(
                ["ps", "-axo", "pid=,ppid=,rss=,pcpu=,command="],
                text=True,
                errors="replace",
                stderr=subprocess.DEVNULL,
            ).splitlines()
        except (PermissionError, FileNotFoundError, subprocess.CalledProcessError):
            rows = []
        descendants = collections.defaultdict(list)
        for row in rows:
            fields = row.split(None, 4)
            if len(fields) == 5:
                pid, ppid, rss, cpu, args = fields
                descendants[int(ppid)].append((int(pid), int(rss), float(cpu), args))

        procs = []
        pending = [child.pid]
        while pending:
            children = descendants[pending.pop()]
            procs.extend(children)
            pending.extend(row[0] for row in children)
        workers = [
            p for p in procs if "__check-worker" in p[3] or "__parallel-check" in p[3]
        ]
        clang = sum("clang" in p[3].split(" ")[0] for p in procs)
        print(
            round(elapsed, 2),
            sum(p[1] for p in procs),
            round(sum(p[2] for p in procs), 1),
            len(workers),
            round(sum(p[2] for p in workers), 1),
            clang,
            sep="\t",
            file=samples,
            flush=True,
        )
        for key, token in (
            ("compiler", " __core-compiler "),
            ("emit-c", " __core-c "),
            ("bridge", "scripts/core-bridge --c-runtime"),
            ("link", "-flto=thin -framework"),
            ("runtime-link", "-DNUPP_CORE_C_RUNTIME "),
            ("runtime-link", "-DNUPP_CORE_CATALOG_RUNTIME "),
            ("guard-link", "/guard.c "),
        ):
            if any(token in p[3] for p in procs):
                phases.setdefault(key, [elapsed, elapsed])[1] = elapsed
        active_out = (
            next((root / ".nupp/core-cli").glob(".build.*"), out) if launcher else out
        )
        for path in active_out.glob(".native-stage/.bridge/*/runtime/*.o"):
            try:
                size = path.stat().st_size
                if size > objects.get(path.name, 0):
                    objects[path.name] = size
                    object_hashes[path.name] = hashlib.sha256(
                        path.read_bytes()
                    ).hexdigest()
            except FileNotFoundError:
                pass
        if not source_files:
            directory = active_out / ".native-stage/.runtime-source"
            if (
                (active_out / ".native-stage/catalog-facts").exists()
                and (directory / "dispatch.c").is_file()
                and (directory / "weakindex.c").is_file()
            ):
                source_files = {
                    p.name: p.stat().st_size for p in directory.glob("*") if p.is_file()
                }
                if label == "body" and source_files and not (base / "c-input").exists():
                    shutil.copytree(directory, base / "c-input")
                source_hashes = {
                    p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                    for p in directory.glob("*")
                    if p.is_file()
                }
        time.sleep(1)
    info.update(
        rc=child.returncode,
        wall=time.monotonic() - start,
        after=cache_stats(),
        objects=objects,
        objectHashes=object_hashes,
        generated=source_files,
        sourceHashes=source_hashes,
        sampledPhases=phases,
        sampledStoreGrowth=store_changes,
    )
if launcher and child.returncode == 0:
    install = root / ".nupp/core-cli"
    actual = install / (install / "current").read_text().strip()
    out.parent.mkdir(parents=True, exist_ok=True)
    out.symlink_to(actual, target_is_directory=True)
    (logs / "cold-build.log").write_bytes((install / "build.log").read_bytes())
info["outputs"] = {
    str(p.relative_to(out)): [
        p.stat().st_size,
        hashlib.sha256(p.read_bytes()).hexdigest(),
    ]
    for p in out.rglob("*")
    if p.is_file()
}
(logs / (label + ".json")).write_text(json.dumps(info, indent=2))
print(label, info["rc"], round(info["wall"], 2), flush=True)
sys.exit(info["rc"])
