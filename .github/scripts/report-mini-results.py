"""Publish private mini results on the corresponding public Nupp PR heads."""
import json
import re
import subprocess
import sys
from pathlib import Path

REPO = "repos/nupp-lang/nupp"
RUNS = "https://github.com/mtdowling/nupp-runners/actions/runs"
CONTEXT = "mini/ci"
STATES = {"success": "success", "failure": "failure", "cancelled": "error", "skipped": "error"}


def results(lines):
    records = {}
    for line in lines:
        ref = line.split()[-1]
        request = re.fullmatch(r"refs/tags/request/([1-9][0-9]*)/([0-9a-f]{40})", ref)
        if request:
            records.setdefault(request.groups(), (0, 0, "pending"))
            continue
        result = re.fullmatch(
            r"refs/tags/result/([1-9][0-9]*)/([0-9a-f]{40})/([0-9]+)/([0-9]+)/(success|failure|cancelled|skipped)",
            ref,
        )
        if result:
            pr, head, run, attempt, outcome = result.groups()
            key = (pr, head)
            candidate = (int(run), int(attempt), STATES[outcome])
            records[key] = max(records.get(key, candidate), candidate)
    return records


def api(route, *args):
    output = subprocess.check_output(["gh", "api", route, *args], text=True)
    return json.loads(output)


def report(records):
    pages = api(f"{REPO}/pulls?state=open&per_page=100", "--paginate", "--slurp")
    for page in pages:
        for pr in page:
            if pr["user"]["id"] != 190930 or pr["draft"]:
                continue
            head = pr["head"]["sha"]
            result = records.get((str(pr["number"]), head))
            if result is None:
                continue
            run, _, state = result
            target = f"{RUNS}/{run}" if run else RUNS
            pages_of_statuses = api(f"{REPO}/commits/{head}/statuses?per_page=100", "--paginate", "--slurp")
            current = next((s for page in pages_of_statuses for s in page if s["context"] == CONTEXT), {})
            if current.get("state") == state and current.get("target_url") == target:
                continue
            api(f"{REPO}/statuses/{head}", "-f", f"state={state}", "-f", f"context={CONTEXT}",
                "-f", f"target_url={target}", "-f", "description=Mac mini checks on macOS and Ubuntu ARM64")
            print(f"PR #{pr['number']} {head[:12]} {state}")


if __name__ == "__main__":
    report(results(Path(sys.argv[1]).read_text().splitlines()))
