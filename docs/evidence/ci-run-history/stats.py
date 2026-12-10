#!/usr/bin/env python3
"""Print the CI timing tables the evidence READMEs quote, from runs.tsv.

Usage: python3 stats.py [--before-end TIME] [--after-start TIME]
Wall time is run creation to the run's last update. Feedback is run creation
to the end of the `required-ci` job. Waits are job start minus job creation.
"""
import csv, statistics, sys
from datetime import datetime

BEFORE_END = "2026-12-09T07:33:37Z"  # #666 merged: first change of the set
AFTER_START = "2026-12-10T04:19:50Z"  # #695 merged: last change of the set
FULL_JOBS = 90  # a run that selected the whole matrix executes 100+ jobs


def when(s):
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ")


def pct(xs, p):
    xs = sorted(xs)
    return xs[max(0, -(-len(xs) * p // 100) - 1)]


def line(label, xs, unit=60.0, fmt="{:.1f}"):
    if not xs:
        return f"| {label} | 0 | | | | |"
    f = lambda v: fmt.format(v / unit)
    return (f"| {label} | {len(xs)} | {f(statistics.mean(xs))} | "
            f"{f(statistics.median(xs))} | {f(pct(xs, 95))} | {f(max(xs))} |")


def load():
    with open(__file__.rsplit("/", 1)[0] + "/runs.tsv") as fh:
        rows = list(csv.DictReader(fh, delimiter="\t"))
    for r in rows:
        r["wall"] = (when(r["updated"]) - when(r["created"])).total_seconds()
        r["fb"] = ((when(r["required_ci_end"]) - when(r["created"])).total_seconds()
                   if r["required_ci_end"] else None)
        r["jobs"] = int(r["jobs"])
        r["rm"] = float(r["runner_min"])
    return rows


def period(r):
    if r["created"] < BEFORE_END:
        return "before"
    return "after" if r["created"] >= AFTER_START else "between"


def event_ok(r, ev):
    return (r["event"] == ev and r["conclusion"] == "success"
            and (ev != "push" or r["ref"] == "core-dev"))


def main():
    rows = load()
    head = "| Sample | Runs | Mean | Median | p95 | Max |\n| --- | ---: | ---: | ---: | ---: | ---: |"
    print("## Wall time in minutes, run creation to last update\n")
    print(head)
    for ev in ("push", "merge_group", "pull_request"):
        for per in ("before", "between", "after"):
            xs = [r["wall"] for r in rows if event_ok(r, ev) and period(r) == per]
            print(line(f"{ev} {per}", xs))
    print("\n## Same, full-matrix runs only (at least 90 executed jobs)\n")
    print(head)
    for ev in ("push", "merge_group", "pull_request"):
        for per in ("before", "between", "after"):
            xs = [r["wall"] for r in rows if event_ok(r, ev) and period(r) == per and r["jobs"] >= FULL_JOBS]
            print(line(f"{ev} {per}", xs))
    print("\n## Runner-minutes per run\n")
    print(head)
    for ev in ("push", "merge_group", "pull_request"):
        for per in ("before", "between", "after"):
            xs = [r["rm"] for r in rows if event_ok(r, ev) and period(r) == per]
            print(line(f"{ev} {per}", xs, 1.0, "{:.0f}"))
    print("\n## Ordinary pull request runs (30 to 89 executed jobs), minutes\n")
    print(head)
    for per in ("before", "between", "after", "all"):
        sel = [r for r in rows if event_ok(r, "pull_request") and 30 <= r["jobs"] < FULL_JOBS
               and r["fb"] is not None and (per == "all" or period(r) == per)]
        print(line(f"feedback {per}", [r["fb"] for r in sel]))
        print(line(f"first runner wait {per}", [float(r["first_wait_s"]) for r in sel]))
        print(line(f"longest job wait {per}", [float(r["max_wait_s"]) for r in sel]))
        print(line(f"execution (feedback - first wait) {per}", [r["fb"] - float(r["first_wait_s"]) for r in sel]))
    print("\n## Broad merge-queue runs (at least 90 executed jobs), minutes\n")
    print(head)
    for per in ("before", "between", "after", "all"):
        sel = [r for r in rows if event_ok(r, "merge_group") and r["jobs"] >= FULL_JOBS
               and r["fb"] is not None and (per == "all" or period(r) == per)]
        print(line(f"feedback {per}", [r["fb"] for r in sel]))
        print(line(f"first runner wait {per}", [float(r["first_wait_s"]) for r in sel]))
        print(line(f"longest job wait {per}", [float(r["max_wait_s"]) for r in sel]))
        for plat in ("linux", "windows", "macos"):
            xs = [float(r[f"{plat}_end_s"]) for r in sel if r[f"{plat}_end_s"]]
            print(line(f"{plat} legs finish {per}", xs))


if __name__ == "__main__":
    main()
