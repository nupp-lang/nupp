#!/usr/bin/env bash
# Record one row per required run with the queue and runner times from the API.
set -euo pipefail

results=build/ci-record
scripts="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$results"
record="$results/${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}.json"
inputs=$(mktemp -d)
trap 'rm -rf "$inputs"' EXIT

read_api() {
  local output=$1 fallback=$2
  shift 2
  if ! gh api "$@" > "$output"; then
    printf '%s\n' "$fallback" > "$output"
  fi
}

run_path="repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
read_api "$inputs/run" '{}' "$run_path"
read_api "$inputs/jobs" '[]' --paginate --slurp "$run_path/attempts/$GITHUB_RUN_ATTEMPT/jobs"

# Read API responses from files so a matrix listing can exceed the command-line limit.
jq -nSe -L "$scripts" --slurpfile run "$inputs/run" --slurpfile pages "$inputs/jobs" \
  --argjson selection "${SELECTION:-null}" -f "$scripts/record-required-run.jq" > "$inputs/record"
mv "$inputs/record" "$record"
jq '{revision, event, queueSeconds, executionSeconds, criticalJob, runnerMinutes, conclusion}' "$record"
