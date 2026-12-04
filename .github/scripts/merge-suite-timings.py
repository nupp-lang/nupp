"""Keep one timing history per platform and publish only new shard measurements."""

import argparse
import json
import math
from pathlib import Path


def read(path):
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def durations(timings):
    if not isinstance(timings, dict):
        return {}
    return {
        name: ms
        for name, ms in timings.items()
        if type(ms) in (float, int) and 0 < ms <= 24 * 60 * 60 * 1000 and math.isfinite(ms)
    }


def timing_record(path):
    data = read(path)
    cases = data.get("cases", {})
    return {
        "suites": durations(data.get("suites")),
        "cases": {suite: durations(timings) for suite, timings in cases.items()}
        if isinstance(cases, dict) else {},
    }


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")


def changes(snapshot, shard):
    baseline = timing_record(snapshot)
    current = timing_record(shard)
    changed_cases = {}
    for suite, cases in current["cases"].items():
        changed = {
            name: value for name, value in cases.items()
            if value != baseline["cases"].get(suite, {}).get(name)
        }
        if changed:
            changed_cases[suite] = changed
    return {
        "suites": {
            name: value for name, value in current["suites"].items()
            if value != baseline["suites"].get(name)
        },
        "cases": changed_cases,
    }


def merge(history, shards):
    for path in sorted(shards.glob("suite-timings-*/*.json"), key=lambda path: (
        int(path.parent.name.split("-", 3)[2]), path.parent.name, path.name
    )):
        if path.name not in {"Linux-ARM64.json", "Windows-X64.json", "macOS-ARM64.json"}:
            continue
        destination = history / path.name
        old, new = timing_record(destination), timing_record(path)
        for name, value in new["suites"].items():
            old["suites"][name] = value
        for suite, cases in new["cases"].items():
            old["cases"].setdefault(suite, {}).update(cases)
        write(destination, old)
    for path in sorted(history.glob("*.json")):
        print(f"{path.stem}: {len(timing_record(path)['suites'])} measured suites")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    delta = commands.add_parser("delta")
    for name in ("snapshot", "shard", "output"):
        delta.add_argument(name, type=Path)
    collect = commands.add_parser("merge")
    for name in ("history", "shards"):
        collect.add_argument(name, type=Path)
    args = parser.parse_args()
    if args.command == "delta":
        data = changes(args.snapshot, args.shard)
        if any(data.values()):
            write(args.output, data)
    else:
        merge(args.history, args.shards)
