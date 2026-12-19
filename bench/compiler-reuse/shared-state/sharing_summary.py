"""Summarize complete sharing pilot sessions and compare their cycles."""

import json
import math
import random
import statistics


def bootstrap(per_session, statistic, draws=10000, seed=7):
    """95% bootstrap interval of `statistic` over sessions resampled whole."""
    rng = random.Random(seed)
    values = []
    for _ in range(draws):
        values.append(statistic([rng.choice(per_session) for _ in per_session]))
    values.sort()
    return {"low": values[int(0.025 * draws)], "high": values[int(0.975 * draws) - 1]}


def p95(values):
    ordered = sorted(values)
    return ordered[math.ceil(0.95 * len(ordered)) - 1]


def summarize_single(rows, work, scenario):
    mine = [r for r in rows if r.get("workload") == work["name"] and r.get("scenario") == scenario]
    entry = {"workload": work["name"], "scenario": scenario}
    if scenario == "stress":
        stress = [r for r in mine if r.get("kind") == "stress"]
        if not stress:
            return entry
        footprints = [r for r in stress if "footprintKiB" in r]
        entry["revisions"] = len(stress)
        entry["revisionMs"] = {"median": statistics.median(r["ms"] for r in stress), "p95": p95([r["ms"] for r in stress])}
        # Footprint every 50 revisions: the first and last tenth say whether
        # retention keeps growing.
        entry["footprintKiB"] = [[r["revision"], r["footprintKiB"]] for r in footprints]
        session = next((r for r in reversed(mine) if r.get("kind") == "session"), {})
        for field in ("quiescentFootprintKiB", "postEvictionFootprintKiB", "evictionMs", "evictionRecoveryMs"):
            if field in session:
                entry[field] = session[field]
        return entry
    attempts = [r for r in mine if r.get("kind") == "cycle"]
    cycles = [r for r in attempts if not r["warmup"]]
    server = [r for r in mine if r.get("kind") == "server" and r.get("item") == "request"]
    if not cycles:
        return entry
    for role in ("editor", "agent", "cli"):
        steps = {}
        for step in cycles[0].get(role, {}):
            values = [r[role][step] for r in cycles if role in r]
            steps[step] = {"median": statistics.median(values), "p95": p95(values)}
        entry[role] = steps
    # When the server coalesces callers, it logs the dispatch under the
    # first connection. A shorter series cannot be aligned to agent cycles.
    names = {"textDocument/diagnostic": "diagnosticMs", "textDocument/references": "referencesMs", "nupp/artifact": "artifactMs"}
    entry["agentServerMs"] = {}
    entry["agentTransportMs"] = {}
    entry["agentRequestsWithoutTimings"] = {}
    for method, step in names.items():
        server_times = [r["totalMs"] for r in server if r.get("conn") == 2 and r["method"] == method]
        if len(server_times) != len(attempts):
            entry["agentRequestsWithoutTimings"][method] = len(attempts) - len(server_times)
            continue
        measured = [(r["agent"][step], ms) for r, ms in zip(attempts, server_times) if not r["warmup"]]
        entry["agentServerMs"][method] = statistics.median(ms for _, ms in measured)
        entry["agentTransportMs"][step] = statistics.median(elapsed - ms for elapsed, ms in measured)
    return entry


def last_attempts(rows):
    """The rows with only the last attempt of each session's cycles.

    A run stopped inside a session leaves that session's first cycles behind
    and no session line; the resumed run measures the session again from
    cycle 1. Only the cycles after a session's last cycle 1 are its own.
    """
    starts = {}
    for index, r in enumerate(rows):
        if r.get("kind") == "cycle" and r.get("cycle") == 1:
            starts[(r.get("workload"), r.get("scenario"), r.get("route"), r.get("pair"))] = index
    kept = []
    for index, r in enumerate(rows):
        key = (r.get("workload"), r.get("scenario"), r.get("route"), r.get("pair"))
        if r.get("kind") == "cycle" and index < starts.get(key, 0):
            continue
        kept.append(r)
    return kept


def summarize(rows, config, scenario_routes, single_scenarios):
    rows = last_attempts(rows)
    finished = {tuple(r["key"]) for r in rows if r.get("kind") == "session"}
    results = []
    for work in config["workloads"]:
        for scenario in work["scenarios"]:
            if scenario in single_scenarios:
                results.append(summarize_single(rows, work, scenario))
                continue
            routes = scenario_routes[scenario]
            entry = {"workload": work["name"], "scenario": scenario, "routes": {}}
            measured = [
                r
                for r in rows
                if r.get("workload") == work["name"]
                and r.get("scenario") == scenario
                and r.get("kind") == "cycle"
                and not r["warmup"]
                and (work["name"], scenario, r["route"], r["pair"]) in finished
            ]
            pairs = sorted({r["pair"] for r in measured})
            for route in routes:
                mine = [r for r in measured if r["route"] == route]
                if not mine:
                    continue
                by_pair = {p: [r["totalMs"] for r in mine if r["pair"] == p] for p in pairs}
                medians = [statistics.median(v) for v in by_pair.values() if v]
                entry["routes"][route] = {
                    "sessions": len(medians),
                    "samples": len(mine),
                    "loopMs": statistics.median(medians),
                    "loopMsInterval": bootstrap(medians, statistics.median),
                    "p95Ms": p95([r["totalMs"] for r in mine]),
                    "steps": {
                        step: statistics.median(r[step] for r in mine)
                        for step in ("checkMs", "referencesMs", "artifactMs")
                        if step in mine[0]
                    },
                }
                for field in ("editorDiagnosticsMs", "editorReferencesMs", "cancelMs"):
                    if field in mine[0]:
                        entry["routes"][route][field] = {
                            "median": statistics.median(r[field] for r in mine),
                            "p95": p95([r[field] for r in mine]),
                        }
            baseline = routes[0]
            for route in routes[1:]:
                paired = []
                for p in pairs:
                    a = [r["totalMs"] for r in measured if r["route"] == baseline and r["pair"] == p]
                    b = [r["totalMs"] for r in measured if r["route"] == route and r["pair"] == p]
                    if a and b:
                        paired.append((statistics.median(a), statistics.median(b)))
                if not paired:
                    continue
                ratio = lambda s: statistics.median(a / b for a, b in s)
                saving = lambda s: statistics.median(a - b for a, b in s)
                entry["routes"][route]["speedup"] = dict(median=ratio(paired), **bootstrap(paired, ratio))
                entry["routes"][route]["savingMs"] = dict(median=saving(paired), **bootstrap(paired, saving))
            agree = {}
            for variant in sorted({r["variant"] for r in measured}, key=str):
                seen = {}
                for route in routes:
                    seen[route] = sorted(
                        {
                            json.dumps([r.get("diagnostics"), r.get("references"), r.get("artifactDigest")])
                            for r in measured
                            if r["route"] == route and r["variant"] == variant
                        }
                    )
                if any(seen.values()):
                    agree[str(variant)] = seen
            entry["answers"] = agree
            results.append(entry)
    sessions = [r for r in rows if r.get("kind") == "session"]
    launch = {}
    for r in rows:
        if r.get("kind") == "launch":
            launch.setdefault(r["workload"], []).append(r["ms"])
    launchMs = {w: {"median": statistics.median(v), "samples": len(v)} for w, v in launch.items()}
    return {"config": config, "results": results, "launchMs": launchMs, "sessions": sessions}
