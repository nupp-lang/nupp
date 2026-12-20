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

write "$root/jobs.json" '{"name":"exactly ten","started_at":"2026-01-01T00:00:00Z","completed_at":"2026-01-01T00:10:00Z"}'
printf '%s\n' '{"name":"long check","started_at":"2026-01-01T00:00:00Z","completed_at":"2026-01-01T00:15:30Z"}' \
  '{"name":"quarter minute","started_at":"2026-01-01T00:00:00Z","completed_at":"2026-01-01T00:14:15Z"}' \
  '{"name":"skipped","started_at":"2026-01-01T00:00:00Z","completed_at":"2026-01-01T00:50:00Z","conclusion":"skipped"}' \
  '{"name":"unfinished","started_at":"2026-01-01T00:00:00Z"}' >> "$root/jobs.json"
write "$first/suite-timings-1-other/Windows-ARM64.json" '{"cases":{"shell":{"compile":63000,"exactlyMinute":60000}}}'
write "$first/suite-timings-2-other/Windows-ARM64.json" '{"cases":{"shell":{"compile":82000}}}'
write "$first/suite-timings-2-other/Windows-X64.json" '{"cases":{"shell":{"compile":66000}}}'
bash "$driver" summary "$first" "$root/jobs.json" > "$root/summary"
diff -u <(cat <<'SUMMARY'
### Jobs over 10 minutes

- 15.5 min: long check
- 14.2 min: quarter minute

### Test cases over 60 seconds

- 82 s: shell/compile (Windows-ARM64)
- 66 s: shell/compile (Windows-X64)
SUMMARY
) "$root/summary"

: > "$root/jobs.json"
bash "$driver" summary "$root/absent" "$root/jobs.json" > "$root/summary"
diff -u <(printf '### Jobs over 10 minutes\n\nNone.\n\n### Test cases over 60 seconds\n\nNone.\n') "$root/summary"
