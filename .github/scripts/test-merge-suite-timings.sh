#!/usr/bin/env bash
set -euo pipefail
driver="$(dirname "$0")/merge-suite-timings.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
history="$root/history"
first="$root/first"
second="$root/second"
windows="$history/Windows-X64.json"
arm="$history/Windows-ARM64.json"
linux="$history/Linux-ARM64.json"

write() {
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" > "$1"
}

for lane in shell shared isolated; do
  write "$first/suite-timings-1-windows-$lane-1/Windows-X64.json" \
    "{\"suites\":{\"$lane\":10},\"cases\":{\"$lane\":{\"initial\":8}}}"
done
write "$first/suite-timings-1-windows-arm-shared-1/Windows-ARM64.json" '{"suites":{"shared":4}}'
write "$first/suite-timings-1-linux-shell-1/Linux-ARM64.json" '{"suites":{"shell":3}}'
bash "$driver" merge "$history" "$first" > "$root/output"
jq -e '.suites == {shell: 10, shared: 10, isolated: 10}' "$windows" > /dev/null
jq -e '.suites == {shared: 4}' "$arm" > /dev/null

for attempt in 2 11; do
  jq --argjson attempt "$attempt" '.suites.shell = $attempt | .cases.shell.additional = $attempt' "$windows" > "$root/runner.json"
  delta="$second/suite-timings-$attempt-windows-shell-1/Windows-X64.json"
  bash "$driver" delta "$windows" "$root/runner.json" "$delta"
  jq -e --argjson attempt "$attempt" '.suites == {shell: $attempt} and .cases == {shell: {additional: $attempt}}' \
    "$delta" > /dev/null
done
write "$second/suite-timings-2-windows-shell-2/Windows-X64.json" '{"cases":{"shell":{"initial":99}}}'
write "$second/suite-timings-3-windows-arm-isolated/Windows-ARM64.json" '{"suites":{"isolated":9}}'
write "$second/suite-timings-3-unused/Untracked-ARCH.json" '{"suites":{"ignored":1}}'
bash "$driver" merge "$history" "$second" > "$root/output"
jq -e '.suites == {shell: 11, shared: 10, isolated: 10} and .cases.shell == {initial: 99, additional: 11}' \
  "$windows" > /dev/null
jq -e '.suites == {shared: 4, isolated: 9}' "$arm" > /dev/null
jq -e '.suites == {shell: 3}' "$linux" > /dev/null
[[ ! -e $history/Untracked-ARCH.json ]]
[[ $(< "$root/output") == *'Windows-ARM64: 2 measured suites'* ]]

write "$root/invalid.json" '{"suites":{"valid":2,"zero":0,"negative":-2,"boolean":true,"nan":NaN,"huge":1e500,"text":"3"}}'
bash "$driver" delta "$root/absent.json" "$root/invalid.json" "$root/cleaned.json"
jq -e '.suites == {valid: 2} and .cases == {}' "$root/cleaned.json" > /dev/null
bash "$driver" delta "$windows" "$windows" "$root/unchanged.json"
[[ ! -e $root/unchanged.json ]]
