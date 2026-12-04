"""Summarize child builds. Only the report leaves the runner."""

import argparse
import collections
import json
import re
from pathlib import Path


def changed_names(directory, component, before, after):
    def snapshot(identity):
        if not re.fullmatch("[0-9a-f]+", identity or ""):
            return {}
        path = directory / (identity + ".json")
        return json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}

    old, new = snapshot(before), snapshot(after)
    changed = {name for name in old.keys() | new.keys() if old.get(name) != new.get(name)}
    if component == "files":
        changed = {name if name.startswith("<root>/") else Path(name.replace("\\", "/")).name
                   for name in changed}
    return sorted(changed)


def summarize(directory):
    events = []
    incomplete = 0
    for path in sorted(directory.glob("*.jsonl")):
        for line in path.read_bytes().splitlines():
            try:
                events.append(json.loads(line))
            except (UnicodeDecodeError, ValueError):
                incomplete += 1

    cases, builds, lookups, emissions, phases = [], [], [], [], []
    keys, previous = {}, {}
    for event in sorted(events, key=lambda e: e.get("timeMs", 0)):
        kind, pid = event["kind"], event.get("pid")
        context = {"pid": pid, "case": event.get("case")}
        if kind == "case":
            cases.append({**context, "durationMs": round(event["durationMs"])})
        elif kind == "build":
            timing = event["timing"]
            builds.append({**context, "operation": event["operation"],
                           "durationMs": round(timing["totalMs"]),
                           "compiled": timing["compiledModules"], "reused": timing["reusedModules"],
                           "phaseMs": {p["name"]: round(p["durationMs"]) for p in timing["phases"]}})
        elif kind == "bundle-phase":
            phases.append({**context, "entry": event["entry"], "phase": event["phase"],
                           "durationMs": round(event["durationMs"])})
        elif kind == "bundle-unavailable":
            lookups.append({**context, "entry": event["entry"], "hit": False, "reason": event["reason"]})
        elif kind == "module-emission":
            emissions.append({**context, "entry": event["entry"], "lowered": event["lowered"],
                              "reused": event["reused"]})
        elif kind == "bundle-key":
            keys[pid, event["key"]] = event
        elif kind == "bundle-lookup":
            key = keys.get((pid, event["key"]), {})
            workload = event["entry"], key.get("source")
            sections = key.get("inputs", {})
            changes = {}
            if workload[1] and workload in previous:
                for component, identity in sections.items():
                    prior = previous[workload].get(component)
                    if identity != prior:
                        changes[component] = (changed_names(directory, component, prior, identity)
                                              if component in {"environment", "files"} else True)
            reason = (event.get("reason") or "").split(": ", 1)[0]
            lookups.append({**context, "entry": event["entry"], "key": event["key"], "hit": event["hit"],
                            "reason": reason, "changedInputs": changes})
            if sections:
                previous[workload] = sections
    workers = collections.defaultdict(set)
    for case in cases:
        workers[case["case"]].add(case["pid"])
    for row in builds + emissions + lookups + phases:
        owners = workers.get(row["case"], set())
        if len(owners) == 1:
            row["workerPid"] = next(iter(owners))
    return {"cases": cases, "builds": builds, "bundleLookups": lookups, "emissions": emissions,
            "bundlePhases": phases, "incompleteEvents": incomplete}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--summary", type=Path)
    parser.add_argument("--restored-cache")
    parser.add_argument("--before", type=Path)
    parser.add_argument("--after", type=Path)
    args = parser.parse_args()
    report = summarize(args.directory)
    if args.restored_cache is not None:
        report["sharedCache"] = {"restoredKey": args.restored_cache or None}
        for name, path in (("entriesBefore", args.before), ("entriesAfter", args.after)):
            if path and path.exists():
                report["sharedCache"][name] = len(path.read_bytes().splitlines())
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    hits = sum(row["hit"] for row in report["bundleLookups"])
    counts = collections.Counter()
    for build in report["builds"]:
        counts.update(build["phaseMs"])
    lines = [f"Whole-program cache hits: {hits} of {len(report['bundleLookups'])} lookups.",
             f"Recorded {len(report['builds'])} builds and {len(report['cases'])} test cases."]
    lines.extend(f"- {name}: {ms / 1000:.1f} s across builds" for name, ms in counts.most_common(5))
    print("\n".join(lines))
    if args.summary:
        with args.summary.open("a", encoding="utf-8") as out:
            out.write("\n".join(lines) + "\n")
