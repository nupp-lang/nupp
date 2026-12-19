#!/usr/bin/env bash
# Require a successful classifier, every selected job, and no unexpected failure.
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"

printf 'selection: %s\n' "${SELECTION:-<none>}"
needs=${NEEDS:-}
if [[ -z ${needs//[[:space:]]/} ]]; then
  printf 'required-ci: no job results were reported\n' >&2
  exit 1
fi

jq -r 'to_entries | sort_by(.key)[] | "  \(.key) \(.value.result)"' <<< "$needs"
classification=$(jq -c '
  if has("classify") then .classify.result else "absent" end
' <<< "$needs") || exit 1
if [[ $classification != '"success"' ]]; then
  printf 'required-ci: classify concluded %s\n' "$classification" >&2
  exit 1
fi

selection=${SELECTION:-}
if [[ -z ${selection//[[:space:]]/} ]]; then
  printf 'required-ci: no classifier selection was reported\n' >&2
  exit 1
fi

failures=$(jq -nce --argjson needs "$needs" --argjson selection "$selection" \
  --slurpfile coverage "$scripts/../ci-coverage.json" -f "$scripts/require-selected-jobs.jq")
if [[ $failures != '{}' ]]; then
  jq -r 'to_entries | sort_by(.key)[] | "required-ci: \(.key) concluded \(.value | tojson)"' <<< "$failures" >&2
  exit 1
fi
