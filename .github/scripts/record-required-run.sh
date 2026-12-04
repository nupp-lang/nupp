#!/usr/bin/env bash
# One retained row per required run.
#
# "Is the trunk usually green" and "how long does a change wait" were both
# answerable only by opening runs one at a time in a browser, which is why the
# baseline for this work had to be reconstructed by hand from two hundred of
# them. Writing the answer down as the run finishes costs a second and makes the
# next question a query rather than an afternoon.
set -euo pipefail

results=build/ci-record
mkdir -p "$results"

record="$results/${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}.json"

# The run's own timing is only on the API: a workflow cannot see when it was
# created, only when its steps ran, and the difference between those two is
# exactly the queue delay this is here to measure.
python3 - "$record" <<'PY'
import datetime
import json
import os
import subprocess
import sys


def instant(value):
    if not value:
        return None
    return datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))


def seconds(start, end):
    if start is None or end is None:
        return None
    return round((end - start).total_seconds(), 1)


def api_json(path, fallback, paginate=False):
    command = ["gh", "api"]
    if paginate:
        command.extend(("--paginate", "--slurp"))
    command.append(path)
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode:
        return fallback
    return json.loads(result.stdout)


repository = os.environ["GITHUB_REPOSITORY"]
run_id = os.environ["GITHUB_RUN_ID"]
attempt = os.environ["GITHUB_RUN_ATTEMPT"]
run = api_json(f"repos/{repository}/actions/runs/{run_id}", {})
pages = api_json(f"repos/{repository}/actions/runs/{run_id}/attempts/{attempt}/jobs", [], paginate=True)
jobs = [job for page in pages for job in page.get("jobs", [])]

created = instant(run.get("created_at"))
now = datetime.datetime.now(datetime.timezone.utc)


def job_timing(job):
    queued_at = instant(job.get("created_at"))
    job_start = instant(job.get("started_at"))
    elapsed = seconds(job_start, instant(job.get("completed_at")))
    eligible = job.get("conclusion") != "skipped" and job_start is not None
    return {
        "name": job.get("name"),
        "conclusion": job.get("conclusion"),
        "labels": job.get("labels", []),
        "createdAt": job.get("created_at"),
        "startedAt": job.get("started_at"),
        "completedAt": job.get("completed_at"),
        "queueSeconds": seconds(queued_at, job_start) if eligible else None,
        "seconds": elapsed if eligible else None,
        "runnerMinutes": round(elapsed / 60, 1) if eligible and elapsed is not None else None,
        "steps": [
            {
                "name": step.get("name"),
                "conclusion": step.get("conclusion"),
                "seconds": seconds(instant(step.get("started_at")), instant(step.get("completed_at"))),
            }
            for step in job.get("steps") or []
        ],
    }


# GitHub's workflow-start timestamp can precede the first hosted runner.
# Keep both times so dependency and runner queues can be examined separately.
started = min(
    (instant(job["started_at"]) for job in jobs
     if job.get("conclusion") != "skipped" and job.get("started_at")),
    default=instant(run.get("run_started_at")),
)
critical = max(
    (job for job in jobs if job.get("completed_at") and job.get("conclusion") != "skipped"
     and job.get("name") != "required-ci"),
    key=lambda job: instant(job["completed_at"]),
    default=None,
)

# A failed step is what a person opening a red run is looking for, and the one
# thing a conclusion alone never says.
failures = []
for job in jobs:
    if job.get("conclusion") in (None, "success", "skipped"):
        continue
    for step in job.get("steps") or []:
        if step.get("conclusion") not in (None, "success", "skipped"):
            failures.append({
                "job": job.get("name"),
                "step": step.get("name"),
                "conclusion": step.get("conclusion"),
            })

record = {
    "repository": os.environ.get("GITHUB_REPOSITORY"),
    "runId": os.environ.get("GITHUB_RUN_ID"),
    "runAttempt": os.environ.get("GITHUB_RUN_ATTEMPT"),
    "workflow": os.environ.get("GITHUB_WORKFLOW"),
    "event": os.environ.get("GITHUB_EVENT_NAME"),
    "ref": os.environ.get("GITHUB_REF"),
    "revision": os.environ.get("GITHUB_SHA"),
    "createdAt": run.get("created_at"),
    "workflowStartedAt": run.get("run_started_at"),
    "startedAt": started.isoformat() if started else None,
    "criticalJob": critical.get("name") if critical else None,
    "recordedAt": now.isoformat(),
    "queueSeconds": seconds(created, started),
    "executionSeconds": seconds(started, now),
    "selection": json.loads(os.environ["SELECTION"]) if os.environ.get("SELECTION") else None,
    "jobs": [job_timing(job) for job in jobs],
    "failedSteps": failures,
}

# The number the plan's runner-minute target is measured against, so it is
# recorded rather than recomputed from a job list months later.
minutes = [job["runnerMinutes"] for job in record["jobs"] if job["runnerMinutes"] is not None]
record["runnerMinutes"] = round(sum(minutes), 1) if minutes else None

# From the job conclusions rather than from the failed steps: a job can fail
# without any step failing -- a cancellation, or a failure to provision the
# runner at all -- and a row that called those runs green would be a row that
# quietly answered the question this file exists to answer.
record["conclusion"] = (
    "failure"
    if any(job.get("conclusion") not in (None, "success", "skipped") for job in jobs)
    else "success"
)

with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(record, handle, indent=2, sort_keys=True)
    handle.write("\n")

print(json.dumps({key: record[key] for key in
                  ("revision", "event", "queueSeconds", "executionSeconds",
                   "criticalJob", "runnerMinutes", "conclusion")}, indent=2))
PY
