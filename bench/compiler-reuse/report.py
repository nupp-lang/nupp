import json
import re
import statistics
import subprocess
from pathlib import Path

base = Path(__file__).resolve().parent
logs = base / "logs"


def rusage(log):
    # /usr/bin/time -lp: wall and CPU seconds, and the largest process's RSS.
    found = {}
    for key, pattern in (
        ("real", r"^real\s+([\d.]+)"),
        ("user", r"^user\s+([\d.]+)"),
        ("sys", r"^sys\s+([\d.]+)"),
        ("maxRssBytes", r"^\s*(\d+)\s+maximum resident set size"),
    ):
        m = re.search(pattern, log, re.MULTILINE)
        if m:
            found[key] = float(m[1]) if key != "maxRssBytes" else int(m[1])
    return found


rows = {}
for f in sorted(logs.glob("*.json")):
    if not f.with_suffix(".tsv").exists():
        continue
    x = json.loads(f.read_text())
    log = (
        logs / ("cold-build.log" if f.stem == "cold" else f.stem + ".log")
    ).read_text()
    trace = [
        s
        for s in log.splitlines()
        if s.startswith(
            (
                "parallel cold check:",
                "cold catalog wall time:",
                "guest cold catalog:",
                "guest sources:",
                "guest pieces:",
                "guest module workers:",
                "cemit:",
                "nupp: ",
                "cold catalog worker",
                "cold catalog critical",
                "parallel critical",
                "cold check wall",
            )
        )
    ]
    # A row that saw no RSS saw no process (ps was refused or failed), so
    # it is not a sample. With no samples the fields below are null.
    series = [
        row
        for row in (
            list(map(float, s.split()))
            for s in (logs / (f.stem + ".tsv")).read_text().splitlines()[1:]
        )
        if row[1] > 0
    ]
    countKinds = {}
    for k in [
        "scan",
        "check",
        "describe-core",
        "prepare-core",
        "settle-core",
        "emit-core",
    ]:
        sizes = [int(s) for s in re.findall(rf"kind={k} .*?encodedBytes=(\d+)", log)]
        if sizes:
            countKinds[k] = {
                "requests": len(sizes),
                "sent": sum(sizes),
                "max": max(sizes),
                "median": statistics.median(sizes),
            }

    def scan(s):
        m = re.search(r"kind=scan sources=(\d+)", s)
        return int(m[1]) if m else 0

    rows[f.stem] = {
        "wall": round(x["wall"], 2),
        "rssGiB": round(max(t[1] for t in series) / 1024**2, 2) if series else None,
        "meanCores": round(statistics.mean(t[2] for t in series) / 100, 2)
        if series
        else None,
        "meanWorkerCores": round(statistics.mean(t[4] for t in series) / 100, 2)
        if series
        else None,
        "rusage": rusage((logs / (f.stem + ".log")).read_text()),
        "phases": x["sampledPhases"],
        "before": x["before"],
        "after": x["after"],
        "trace": trace,
        "scanFiles": sum(map(scan, log.splitlines())),
        "messages": countKinds,
        "generated": {
            ext: sum(k.endswith(ext) for k in x["generated"]) for ext in [".c", ".h"]
        },
        "objects": len(x["objects"]),
        "objectBytes": sum(x["objects"].values()),
        "bundle": x["outputs"].get("compiler.bundle"),
        "runtime": x["outputs"].get("runtime"),
    }
(logs / "summary.json.tmp").write_text(json.dumps(rows, indent=2))
(logs / "summary.json.tmp").replace(base / "summary.json")
for name, row in rows.items():
    print(
        name,
        row["wall"],
        row["rssGiB"],
        row["meanCores"],
        row["scanFiles"],
        row["objects"],
        row["bundle"],
    )


def elapsed(path):
    return float(re.search(r"^real\s+([\d.]+)", path.read_text(), re.MULTILINE)[1])


project = {}
for path in sorted([*logs.glob("app-*.json"), *logs.glob("check-*.json")]):
    data = json.loads(path.read_text())
    timing = data.get("timing", {})
    record = {
        "wallSeconds": elapsed(path.with_suffix(".time")),
        "ok": data["ok"],
        "diagnostics": data["diagnostics"],
        "checked": timing.get("compiledModules"),
        "reused": timing.get("reusedModules"),
        "phaseMs": {
            phase["name"]: phase["durationMs"] for phase in timing.get("phases", [])
        },
    }
    if path.with_suffix(".receipt").is_file():
        receipt = json.loads(path.with_suffix(".receipt").read_text())
        (entry,) = [p for p in data["written"] if p.endswith(".bundle")]
        record["stdout"] = receipt["output"]
        record["activeBundleSha256"] = next(
            v
            for k, v in receipt["bundles"].items()
            if Path(entry) == Path(k) or Path(entry) == Path("build") / k
        )
    project[path.stem] = record

results = {
    "sourceRevision": (base / "revision").read_text().strip(),
    "seedBootstrap": rusage((logs / "bootstrap.log").read_text()),
    "processLimits": (logs / "limits.txt").read_text().splitlines(),
    "host": {
        "cpu": subprocess.check_output(
            ["sysctl", "-n", "machdep.cpu.brand_string"], text=True
        ).strip(),
        "cores": int(subprocess.check_output(["sysctl", "-n", "hw.ncpu"])),
        "ramBytes": int(subprocess.check_output(["sysctl", "-n", "hw.memsize"])),
        "macOS": subprocess.check_output(
            ["sw_vers", "-productVersion"], text=True
        ).strip(),
        "clang": subprocess.check_output(
            ["xcrun", "clang", "--version"], text=True
        ).splitlines()[0],
    },
    "requestedWorkers": 4,
    "trialsPerCase": 1,
    "units": "Wall times and sampled phase intervals are in seconds. RSS is summed across processes each second and includes shared pages. Per-second samples may be missing (for example when ps is refused); rssGiB, meanCores and meanWorkerCores are then null. Artifact entries are [bytes, SHA256]. Cache entries are [count, bytes].",
    "selfBuilds": rows,
    "referenceOutputs": json.loads((logs / "cold.json").read_text())["outputs"],
    "launcherSeconds": {
        name: elapsed(logs / (name + ".log"))
        for name in ("launcher-noop", "launcher-peer")
    },
    "project": project,
    "cHeaderFanout": json.loads((logs / "c-headers.json").read_text()),
    "watchOutput": (logs / "watch.log").read_text().splitlines()[:4],
}
(base / "results.json").write_text(json.dumps(results, indent=2) + "\n")
