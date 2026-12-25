#!/usr/bin/env bash
set -euo pipefail
driver="$(cd "$(dirname "$0")" && pwd)/record-required-run.sh"
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"

export GITHUB_REPOSITORY=owner/project GITHUB_RUN_ID=42 GITHUB_RUN_ATTEMPT=2
export GITHUB_WORKFLOW=Compiler GITHUB_EVENT_NAME=merge_group GITHUB_REF=refs/heads/core-dev
export GITHUB_SHA=fixture SELECTION='{"preflight":true}' MODE=success

gh() {
  [[ $1 == api && $MODE != api-failure ]] || return 1
  shift
  if [[ $MODE == malformed ]]; then
    printf 'bad JSON\n'
    return
  fi
  case "$*" in
    repos/owner/project/actions/runs/42)
      printf '%s\n' '{"created_at":"2026-01-01T00:00:00Z","run_started_at":"2026-01-01T00:00:05Z"}'
      ;;
    '--paginate --slurp repos/owner/project/actions/runs/42/attempts/2/jobs')
      cat <<'JSON'
[
  {"jobs":[
    {"name":"build","conclusion":"failure","labels":["linux"],
     "created_at":"2026-01-01T00:00:10Z","started_at":"2026-01-01T00:00:20Z",
     "completed_at":"2026-01-01T00:02:20Z","steps":[
       {"name":"check","conclusion":"success","started_at":"2026-01-01T00:00:20Z","completed_at":"2026-01-01T00:01:20Z"},
       {"name":"bundle","conclusion":"failure","started_at":"2026-01-01T00:01:20Z","completed_at":"2026-01-01T00:02:20Z"}
     ]},
    {"name":"skipped","conclusion":"skipped","started_at":"2026-01-01T00:00:06Z",
     "completed_at":"2026-01-01T00:05:00Z"}
  ]},
  {"jobs":[
    {"name":"queued","conclusion":null},
    {"name":"fractional","conclusion":"success","started_at":"2026-01-01T00:00:30Z",
     "completed_at":"2026-01-01T00:00:45Z"},
    {"name":"tied","conclusion":"success","started_at":"2026-01-01T00:01:20Z",
     "completed_at":"2026-01-01T00:02:20Z"},
    {"name":"Nightly result","conclusion":"success","started_at":"2026-01-01T00:02:20Z",
     "completed_at":"2026-01-01T00:03:20Z"}
  ]}
]
JSON
      ;;
    *) return 1 ;;
  esac
}
export -f gh

record=build/ci-record/42-2.json
bash "$driver" > summary.json
jq -e '
  .runId == "42" and .runAttempt == "2" and .repository == "owner/project" and .revision == "fixture" and
  .event == "merge_group" and .queueSeconds == 20 and .runnerMinutes == 4.2 and .conclusion == "failure" and
  .workflowStartedAt == "2026-01-01T00:00:05Z" and .startedAt == "2026-01-01T00:00:20+00:00" and
  .criticalJob == "build" and .selection == {preflight: true} and (.jobs | length) == 6 and
  .jobs[0].labels == ["linux"] and .jobs[0].seconds == 120 and .jobs[0].queueSeconds == 10 and
  .jobs[0].steps[1].seconds == 60 and .jobs[1].seconds == null and .jobs[2].runnerMinutes == null and
  .jobs[3].runnerMinutes == 0.2 and
  .failedSteps == [{job: "build", step: "bundle", conclusion: "failure"}]
' "$record" > /dev/null
jq -e '.conclusion == "failure" and .criticalJob == "build"' summary.json > /dev/null

MODE=api-failure SELECTION= bash "$driver" > summary.json
jq -e '.conclusion == "success" and .jobs == [] and .queueSeconds == null and
  .runnerMinutes == null and .criticalJob == null and .selection == null' "$record" > /dev/null

rm "$record"
if MODE=malformed bash "$driver" > summary.json 2> stderr || [[ -e $record ]]; then
  printf 'Malformed API JSON produced a timing receipt\n' >&2
  exit 1
fi
