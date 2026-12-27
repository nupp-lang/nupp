#!/usr/bin/env bash
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT

failures() {
  jq -nce --argjson needs "$1" --argjson selection "$2" \
    --slurpfile coverage "$fixture/coverage.json" -f "$scripts/require-selected-jobs.jq"
}

printf '%s\n' '{"jobs":{"integration":{"selectedBy":"linux-integration, macos-integration, windows-integration"}}}' \
  > "$fixture/coverage.json"
[[ $(failures '{}' '{"macos-integration":true}') == '{"integration":"absent"}' ]]
[[ $(failures '{}' '{"macos-integration":"true"}') == '{}' ]]
[[ $(failures '{"integration":{"result":"failure"}}' '{}') == '{"integration":"failure"}' ]]
[[ $(failures '{"integration":{"result":"cancelled"}}' '{}') == '{"integration":"cancelled"}' ]]

driver="$scripts/require-selected-jobs.sh"
NEEDS='{"classify":{"result":"success"}}' SELECTION='{}' bash "$driver" > "$fixture/stdout"

reject() {
  if NEEDS=$1 SELECTION=$2 bash "$driver" > "$fixture/stdout" 2> "$fixture/stderr"; then
    printf 'required-ci accepted %s with selection %s\n' "$1" "$2" >&2
    return 1
  fi
  [[ $(< "$fixture/stderr") == *"$3"* ]]
}
reject '' '{}' 'no job results were reported'
reject '{}' '{}' 'classify concluded "absent"'
reject '{"classify":{"result":"skipped"}}' '{}' 'classify concluded "skipped"'
reject '{"classify":{"result":"success"}}' '' 'no classifier selection was reported'
reject '{"classify":{"result":"success"}}' '{"linux-integration":true}' 'concluded "absent"'

linux='{"linux-integration":true,"linux-x64":true}'
complete=$(jq -c '.jobs | map_values({result:"success"})
' "$scripts/../ci-coverage.json")
NEEDS=$complete SELECTION=$linux bash "$driver" > "$fixture/stdout"
# A focused change can still require ARM integration without the x64 backend.
NEEDS=$(jq -c '.["build-linux-x64"].result = "skipped" | .["owned-backend-linux-x64"].result = "skipped" | .["projects-linux-x64"].result = "skipped"' <<< "$complete") \
  SELECTION='{"linux-integration":true,"linux-x64":false}' bash "$driver" > "$fixture/stdout"
for job in build-linux build-linux-x64 owned-backend-linux-x64 projects-linux-x64; do
  reject "$(jq -c --arg job "$job" '.[$job].result = "skipped"' <<< "$complete")" "$linux" "$job concluded"
done
