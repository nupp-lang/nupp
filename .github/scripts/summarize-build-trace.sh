#!/usr/bin/env bash
# Reduce the runner's child-build trace to the public build report.
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"

trace=$1 output=$2
shift 2
summary= restored= collect=false before= after=
while (( $# )); do
  case $1 in
    --summary) summary=$2 ;;
    --restored-cache) collect=true; restored=$2 ;;
    --before) before=$2 ;;
    --after) after=$2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift 2
done

count_lines() {
  if [[ -f $1 ]]; then
    awk 'END { print NR }' "$1"
  else
    printf 'null\n'
  fi
}

cache=null
if [[ $collect == true ]]; then
  cache=$(jq -nc --arg restored "$restored" --argjson before "$(count_lines "$before")" \
    --argjson after "$(count_lines "$after")" '
      {restoredKey: (if $restored == "" then null else $restored end)}
      + (if $before == null then {} else {entriesBefore: $before} end)
      + (if $after == null then {} else {entriesAfter: $after} end)
    ')
fi

shopt -s nullglob
inputs=("$trace"/*.jsonl "$trace"/*.json)
if (( ${#inputs[@]} == 0 )); then
  inputs=(-)
fi
jq -bnR -L "$scripts" --argjson cache "$cache" -f "$scripts/summarize-build-trace.jq" \
  "${inputs[@]}" < /dev/null > "$output"

message=$(jq -br -L "$scripts" '
  include "ci-time";
  def seconds: (decimal(10) | tostring) | if contains(".") then . else . + ".0" end;
  "Whole-program cache hits: \([.bundleLookups[] | select(.hit)] | length) of \(.bundleLookups | length) lookups.",
  "Recorded \(.builds | length) builds and \(.cases | length) test cases.",
  (reduce (.builds[] | .phaseMs | to_entries[]) as $phase (
      {}; .[$phase.key] += $phase.value
    ) | to_entries | to_entries | sort_by(-.value.value, .key) | .[:5][]
    | "- \(.value.key): \(.value.value / 1000 | seconds) s across builds")
' "$output")
printf '%s\n' "$message"
if [[ -n $summary ]]; then
  printf '%s\n' "$message" >> "$summary"
fi
