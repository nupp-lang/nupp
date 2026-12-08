#!/usr/bin/env python3
"""Cancel compiler runs whose merge-queue candidate is no longer usable."""

import argparse
import json
import os
import re
import subprocess
from urllib.parse import quote


WORKFLOW = ".github/workflows/compiler.yml"
QUEUE_BRANCH = re.compile(r"gh-readonly-queue/(?P<base>.+)/pr-[1-9][0-9]*-[0-9a-f]{40}")
LIVE_STATUSES = ("queued", "in_progress", "pending", "waiting", "requested")


def github(path, *options):
    result = subprocess.run(
        ["gh", "api", *options, path], capture_output=True, text=True, check=False
    )
    if result.returncode:
        print(f"Could not read {path}: {result.stderr.strip()}", flush=True)
        return None
    try:
        return json.loads(result.stdout)
    except ValueError:
        print(f"Could not decode {path}", flush=True)
        return None


def active_runs(repo, branch, read):
    path = f"repos/{repo}/actions/workflows/compiler.yml/runs"
    filters = [f"branch={branch}"] if branch else [f"status={s}" for s in LIVE_STATUSES]
    runs = {}
    for filter_value in filters:
        pages = read(
            path,
            "--method", "GET", "--paginate", "--slurp",
            "-f", "event=merge_group", "-f", filter_value, "-F", "per_page=100",
        )
        if not isinstance(pages, list) or not pages:
            return []
        for page in pages:
            if not isinstance(page, dict) or not isinstance(page.get("workflow_runs"), list):
                return []
            for run in page["workflow_runs"]:
                if not isinstance(run, dict):
                    return []
                source = run.get("head_repository")
                if (
                    isinstance(run.get("id"), int)
                    and run.get("event") == "merge_group"
                    and run.get("path") == WORKFLOW
                    and run.get("status") in LIVE_STATUSES
                    and isinstance(source, dict)
                    and source.get("full_name") == repo
                    and (not branch or run.get("head_branch") == branch)
                ):
                    runs[run["id"]] = run
    return runs.values()


def missing_ref(repo, branch, read):
    ref = f"refs/heads/{branch}"
    refs = read(f"repos/{repo}/git/matching-refs/heads/{quote(branch, safe='/')}")
    # The matching-refs endpoint answers successfully with an empty array when
    # there are no matches. An API error supplies no evidence of deletion.
    return isinstance(refs, list) and all(
        isinstance(entry, dict) and isinstance(entry.get("ref"), str) and entry["ref"] != ref
        for entry in refs
    )


def verified_stale(repo, run, read):
    branch = run.get("head_branch")
    head = run.get("head_sha")
    if not isinstance(branch, str) or not isinstance(head, str):
        return False
    target = QUEUE_BRANCH.fullmatch(branch)
    if not target or not re.fullmatch(r"[0-9a-f]{40}", head) or not missing_ref(repo, branch, read):
        return False

    # Successful candidates lose their queue ref when they land too. Keep
    # their runs available to finish and publish their validation artifacts.
    base = quote(target["base"], safe="")
    comparison = read(f"repos/{repo}/compare/{head}...{base}?per_page=1")
    if not isinstance(comparison, dict) or comparison.get("status") not in {"behind", "diverged"}:
        return False

    # The queue can recreate the same ref while we read the target history.
    return missing_ref(repo, branch, read)


def cancel_run(repo, run_id):
    result = subprocess.run(
        ["gh", "api", "-X", "POST", f"repos/{repo}/actions/runs/{run_id}/cancel"],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode:
        print(f"Could not cancel {run_id}: {result.stderr.strip()}", flush=True)


def prune(repo, branch, cancel, read=github):
    if branch and not QUEUE_BRANCH.fullmatch(branch):
        return
    for run in active_runs(repo, branch, read):
        if verified_stale(repo, run, read):
            print(f"Superseded merge-queue run {run['id']} on {run['head_branch']}", flush=True)
            if cancel:
                cancel(repo, run["id"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--branch", default="", help="Inspect only this deleted queue branch.")
    parser.add_argument("--cancel", action="store_true", help="Cancel verified superseded runs.")
    args = parser.parse_args()
    prune(os.environ["GITHUB_REPOSITORY"], args.branch, cancel_run if args.cancel else None)


if __name__ == "__main__":
    main()
