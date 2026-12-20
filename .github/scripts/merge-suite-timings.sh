#!/usr/bin/env bash
# Keep one timing history per platform and publish only new shard measurements.
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"

snapshot() {
  local path=$1
  if [[ -f $path ]] && jq -cs 'if length == 1 then .[0] else {} end' "$path" 2>/dev/null; then
    return
  fi
  printf '{}\n'
}

timings() {
  local mode=$1
  shift
  local path
  for path in "$@"; do
    snapshot "$path"
  done | jq -bncS --arg mode "$mode" -f "$scripts/merge-suite-timings.jq"
}

write_record() {
  local path=$1 record=$2
  mkdir -p "$(dirname "$path")"
  printf '%s\n' "$record" > "$path"
}

delta() {
  local record
  record=$(timings delta "$1" "$2")
  if [[ $record != '{"cases":{},"suites":{}}' ]]; then
    write_record "$3" "$record"
  fi
}

shard_order() {
  local directory name
  for directory in "$1"/suite-timings-*; do
    [[ -d $directory ]] || continue
    name=${directory##*/}
    if [[ $name =~ ^suite-timings-([0-9]+)- ]]; then
      printf '%s\t%s\n' "${BASH_REMATCH[1]}" "$directory"
    fi
  done | LC_ALL=C sort -t $'\t' -k1,1n -k2,2
}

merge() {
  local history=$1 shards=$2 sorted platform destination directory path record
  local sources=()
  sorted=$(shard_order "$shards")
  for platform in Linux-ARM64 macOS-ARM64 Windows-ARM64 Windows-X64; do
    destination="$history/$platform.json"
    sources=("$destination")
    while IFS=$'\t' read -r _ directory; do
      path="$directory/$platform.json"
      if [[ -n $directory && -f $path ]]; then
        sources+=("$path")
      fi
    done <<< "$sorted"
    if (( ${#sources[@]} > 1 )); then
      record=$(timings merge "${sources[@]}")
      write_record "$destination" "$record"
    fi
  done
  for path in "$history"/*.json; do
    [[ -f $path ]] || continue
    platform=${path##*/}
    printf '%s: %s measured suites\n' "${platform%.json}" "$(timings count "$path")"
  done
}

slow_jobs() {
  jq -brs -L "$scripts" '
    include "ci-time";
    map(select(.started_at and .completed_at and .conclusion != "skipped")
      | [(((.completed_at | epoch) - (.started_at | epoch)) / 60), .name]
      | select(.[0] > 10)) | sort | reverse[] | .[0] |= decimal(10) | @tsv
  ' "$1"
}

slow_cases() (
  shopt -s nullglob
  local paths=("$1"/suite-timings-*/*.json)
  if (( ${#paths[@]} )); then
    jq -brn -L "$scripts" '
      include "ci-time";
      [inputs
        | (input_filename | split("/") | last | rtrimstr(".json")) as $platform
        | (.cases // {}) | to_entries[] | .key as $suite
        | .value | to_entries[] | select(.value > 60000)
        | [.value / 1000, $platform, "\($suite)/\(.key)"]]
      | group_by([.[1], .[2]]) | map(max_by(.[0])) | sort | reverse[] | .[0] |= decimal(1) | @tsv
    ' "${paths[@]}"
  fi
)

summary() {
  local jobs cases minutes seconds platform name
  jobs=$(slow_jobs "$2")
  cases=$(slow_cases "$1")
  printf '### Jobs over 10 minutes\n\n'
  if [[ -z $jobs ]]; then
    printf 'None.\n'
  else
    while IFS=$'\t' read -r minutes name; do
      LC_ALL=C printf -- '- %.1f min: %s\n' "$minutes" "$name"
    done <<< "$jobs"
  fi

  printf '\n### Test cases over 60 seconds\n\n'
  if [[ -z $cases ]]; then
    printf 'None.\n'
  else
    while IFS=$'\t' read -r seconds platform name; do
      LC_ALL=C printf -- '- %.0f s: %s (%s)\n' "$seconds" "$name" "$platform"
    done <<< "$cases"
  fi
}

case "${1:-}:$#" in
  delta:4) delta "$2" "$3" "$4" ;;
  merge:3) merge "$2" "$3" ;;
  summary:3) summary "$2" "$3" ;;
  *)
    printf 'usage: %s delta SNAPSHOT SHARD OUTPUT | merge HISTORY SHARDS | summary SHARDS JOBS\n' "$0" >&2
    exit 2
    ;;
esac
