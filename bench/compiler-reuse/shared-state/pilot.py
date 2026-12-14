"""Run the retention pilot: one-shot CLI commands against one retained session.

usage: pilot.py CONFIG.json OUT_DIR [--summarize]

CONFIG names, for each workload, the project root, the file the loop edits, the position it asks references at, and the two
body variants (`from` is replaced by `to`). Each session pair runs the same
cycles through both routes, in alternating order, once with the file
unchanged and once with a body edit every cycle. The compiler is the Nupp
checkout this harness sits in, and a relative root is read from that checkout,
so `../scb-corpus-nupp` is a worktree beside it. Raw samples go to
OUT_DIR/samples.jsonl and the summary to OUT_DIR/summary.json. `--summarize`
writes the summary again from the samples already in OUT_DIR.
"""

import hashlib
import json
import math
import os
import statistics
import subprocess
import sys
import time
from pathlib import Path

here = Path(__file__).resolve().parent
config = json.loads(Path(sys.argv[1]).read_text())
out = Path(sys.argv[2])
summarize_only = sys.argv[3:] == ["--summarize"]
out.mkdir(parents=True, exist_ok=summarize_only)
checkout = here.parents[2]
nupp = str(checkout / "bin/nupp")
pairs = config["pairs"]
cycles = config["cycles"]
warmup = config["warmup"]
env = dict(os.environ, NUPP_CORE_AUTO_REBUILD="0")
samples = None if summarize_only else open(out / "samples.jsonl", "w")


def record(value):
    samples.write(json.dumps(value) + "\n")
    samples.flush()


def timed(argv, cwd, extra=None):
    """Run argv under /usr/bin/time; return wall ms, cpu s, peak RSS, stdout."""
    start = time.monotonic()
    result = subprocess.run(
        ["/usr/bin/time", "-lp", *argv],
        cwd=cwd,
        env=dict(env, **(extra or {})),
        capture_output=True,
        text=True,
        check=False,
    )
    wall = (time.monotonic() - start) * 1000
    cpu, rss = 0.0, 0
    for line in result.stderr.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0] in ("user", "sys"):
            cpu += float(parts[1])
        if line.strip().endswith("maximum resident set size"):
            rss = int(line.split()[0])
    return {"ms": wall, "cpu": cpu, "rss": rss, "code": result.returncode}, result.stdout


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def root(work):
    return str(checkout / work["root"])


def variants(work):
    path = Path(root(work)) / work["file"]
    original = path.read_text()
    edited = original.replace(work["from"], work["to"], 1)
    assert edited != original, "the edit does not apply"
    files = []
    for index, source in enumerate((original, edited)):
        file = out / (work["name"] + "-variant" + str(index) + ".nupp")
        file.write_text(source)
        files.append(file)
    return path, (original, edited), files


def oneshot_cycle(work, path, source):
    cwd = root(work)
    rel = work["file"]
    start = time.monotonic()
    path.write_text(source)
    check, check_out = timed([nupp, "check", "--json", rel], cwd)
    refs, refs_out = timed(
        [nupp, "lsp", "references", "--json", rel, str(work["line"]), str(work["column"])],
        cwd,
    )
    art, art_out = timed([nupp, "lsp", "artifact", "--kind", "bytecode", "--json", rel], cwd)
    total = (time.monotonic() - start) * 1000
    checked = json.loads(check_out)
    artifact = json.loads(art_out)
    return {
        "checkMs": check["ms"],
        "referencesMs": refs["ms"],
        "artifactMs": art["ms"],
        "totalMs": total,
        "cpu": check["cpu"] + refs["cpu"] + art["cpu"],
        "rss": max(check["rss"], refs["rss"], art["rss"]),
        "codes": [check["code"], refs["code"], art["code"]],
        "diagnostics": sorted(str(d.get("code")) for d in checked["diagnostics"]),
        "compiledModules": checked.get("timing", {}).get("compiledModules"),
        "references": len(json.loads(refs_out)["references"]),
        "artifactDigest": digest(artifact["text"]) if artifact.get("text") else None,
    }


def oneshot_session(work, path, texts, mode, pair):
    for cycle in range(1, warmup + cycles + 1):
        variant = (cycle % 2) if mode == "body" else 0
        value = oneshot_cycle(work, path, texts[variant])
        value.update(
            route="oneshot",
            workload=work["name"],
            mode=mode,
            pair=pair,
            cycle=cycle,
            warmup=cycle <= warmup,
            variant=variant,
        )
        record(value)
    path.write_text(texts[0])


def direct_session(work, path, files, mode, pair):
    extra = {
        "SCB_ROOT": root(work),
        "SCB_FILE": str(path),
        "SCB_LINE": str(work["line"]),
        "SCB_COLUMN": str(work["column"]),
        "SCB_CYCLES": str(cycles),
        "SCB_WARMUP": str(warmup),
        "SCB_MODE": mode,
        "SCB_VARIANT0": str(files[0]),
        "SCB_VARIANT1": str(files[1]),
    }
    process, stdout = timed([nupp, "run", str(here / "direct.lua")], root(work), extra)
    assert process["code"] == 0, stdout
    lines = [json.loads(line) for line in stdout.splitlines() if line.startswith("{")]
    for value in lines:
        if "artifactText" in value:
            text = value.pop("artifactText")
            value["artifactDigest"] = digest(text) if text else None
        value.update(route="direct", workload=work["name"], mode=mode, pair=pair)
        record(value)
    record(
        {
            "kind": "process",
            "route": "direct",
            "workload": work["name"],
            "mode": mode,
            "pair": pair,
            "ms": process["ms"],
            "cpu": process["cpu"],
            "rss": process["rss"],
        }
    )


def launch(work):
    value, _ = timed([nupp, "version"], root(work))
    record(dict(value, kind="launch", workload=work["name"]))


if not summarize_only:
    for work in config["workloads"]:
        path, texts, files = variants(work)
        # Prime both routes' disk caches on both variants, so every measured
        # one-shot command starts warm.
        for source in (texts[1], texts[0]):
            oneshot_cycle(work, path, source)
        for _ in range(3):
            launch(work)
        for mode in ("unchanged", "body"):
            for pair in range(pairs):
                first = "oneshot" if pair % 2 == 0 else "direct"
                for route in (first, "direct" if first == "oneshot" else "oneshot"):
                    if route == "oneshot":
                        oneshot_session(work, path, texts, mode, pair)
                    else:
                        direct_session(work, path, files, mode, pair)
        path.write_text(texts[0])
    samples.close()


def session_range(values_by_session):
    """Median of per-session medians, and the lowest and highest of them.

    This is the range of the sessions run, not a confidence interval: two
    sessions are too few to estimate one.
    """
    medians = [statistics.median(v) for v in values_by_session]
    return {
        "median": statistics.median(medians),
        "low": min(medians),
        "high": max(medians),
    }


rows = [json.loads(line) for line in open(out / "samples.jsonl")]
summary = {"config": config, "results": []}
for work in config["workloads"]:
    for mode in ("unchanged", "body"):
        entry = {"workload": work["name"], "mode": mode}
        measured = [
            r
            for r in rows
            if r.get("workload") == work["name"]
            and r.get("mode") == mode
            and r.get("kind", "cycle") == "cycle"
            and not r["warmup"]
        ]
        for route in ("oneshot", "direct"):
            mine = [r for r in measured if r["route"] == route]
            sessions = [[r["totalMs"] for r in mine if r["pair"] == p] for p in range(pairs)]
            totals = sorted(r["totalMs"] for r in mine)
            entry[route] = {
                "loopMs": session_range(sessions),
                "p95Ms": totals[math.ceil(0.95 * len(totals)) - 1],
                "steps": {
                    step: statistics.median(r[step] for r in mine)
                    for step in ("checkMs", "referencesMs", "artifactMs")
                },
                "samples": len(mine),
            }
        ratios = []
        savings = []
        for p in range(pairs):
            a = statistics.median(r["totalMs"] for r in measured if r["route"] == "oneshot" and r["pair"] == p)
            b = statistics.median(r["totalMs"] for r in measured if r["route"] == "direct" and r["pair"] == p)
            ratios.append([a / b])
            savings.append([a - b])
        entry["speedup"] = session_range(ratios)
        entry["savingMs"] = session_range(savings)
        # The same answers from both routes, per variant.
        agree = {}
        for variant in (0, 1):
            seen = {
                route: {
                    json.dumps([r["diagnostics"], r["references"], r["artifactDigest"]])
                    for r in measured
                    if r["route"] == route and r["variant"] == variant
                }
                for route in ("oneshot", "direct")
            }
            if seen["oneshot"] or seen["direct"]:
                agree[str(variant)] = {k: sorted(v) for k, v in seen.items()}
        entry["answers"] = agree
        summary["results"].append(entry)
summary["launch"] = [r for r in rows if r.get("kind") == "launch"]
summary["directProcesses"] = [r for r in rows if r.get("kind") == "process"]
summary["opens"] = [r for r in rows if r.get("kind") == "open"]
(out / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
print(json.dumps(summary["results"], indent=2))
