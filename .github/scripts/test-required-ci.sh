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

printf '%s\n' '{"jobs":{"build-linux":{"selectedBy":"linux-integration"}}}' > "$fixture/coverage.json"
mini_case() {
  local needs
  needs=$(jq -nc --arg hosted "$1" --arg request "$2" --arg ready "$3" '
    {"build-linux": {result: $hosted}, "mini-linux": {result: $request, outputs: {ready: $ready}}}
  ')
  [[ $(failures "$needs" '{"linux-integration":true}') == "$4" ]]
}
mini_case skipped success true '{}'
mini_case skipped success false '{"build-linux":"skipped"}'
mini_case skipped failure true '{"build-linux":"skipped"}'
mini_case failure success true '{"build-linux":"failure"}'
mini_case success failure '' '{}'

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

# A Mini compiler can satisfy the ARM build. It cannot replace either
# the Linux x64 compiler or the jobs that consume it.
linux='{"linux-integration":true,"linux-x64":true}'
complete=$(jq -c '.jobs | map_values({result:"success"})
  | .["mini-linux"].outputs.ready = "true" | .["build-linux"].result = "skipped"' "$scripts/../ci-coverage.json")
NEEDS=$complete SELECTION=$linux bash "$driver" > "$fixture/stdout"
# A focused change can still require ARM integration without the x64 backend.
NEEDS=$(jq -c '.["build-linux-x64"].result = "skipped" | .["owned-backend-linux-x64"].result = "skipped"' <<< "$complete") \
  SELECTION='{"linux-integration":true,"linux-x64":false}' bash "$driver" > "$fixture/stdout"
for job in build-linux-x64 owned-backend-linux-x64; do
  reject "$(jq -c --arg job "$job" '.[$job].result = "skipped"' <<< "$complete")" "$linux" "$job concluded"
done

# Both hosted and local validation run this file. Exercise the handoff
# whose ready output decides whether the hosted build has to run.
bash "$scripts/test-route-mini-compiler.sh"
