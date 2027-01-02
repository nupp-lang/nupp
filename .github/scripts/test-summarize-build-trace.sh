#!/usr/bin/env bash
set -euo pipefail
driver="$(dirname "$0")/summarize-build-trace.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
trace="$root/trace"
mkdir "$trace"

cat > "$trace/worker.jsonl" <<'JSONL'
{"kind":"case","timeMs":8,"pid":11,"case":"cli/shell","durationMs":60.5}
{"kind":"case","timeMs":8,"pid":13,"case":"cli/overlap","durationMs":90}
{"kind":"case","timeMs":8,"pid":14,"case":"cli/overlap","durationMs":70}
JSONL
cat > "$trace/build.jsonl" <<'JSONL'
{"kind":"build","timeMs":4,"pid":22,"case":"cli/shell","operation":"build","timing":{"totalMs":3500.5,"compiledModules":4,"reusedModules":2,"phases":[{"name":"check","durationMs":2500},{"name":"emit","durationMs":1000}]}}
{"kind":"bundle-key","timeMs":1,"pid":22,"case":"cli/shell","entry":"src/example.nupp","key":"first","source":"source","inputs":{"environment":"aa","files":"bb","target":"cc"}}
{"kind":"bundle-lookup","timeMs":2,"pid":22,"case":"cli/shell","entry":"src/example.nupp","key":"first","hit":false,"reason":"cold: runner detail"}
{"kind":"bundle-key","timeMs":3,"pid":22,"case":"cli/shell","entry":"src/example.nupp","key":"second","source":"source","inputs":{"environment":"dd","files":"ee","target":"ff"}}
{"kind":"bundle-lookup","timeMs":4,"pid":22,"case":"cli/shell","entry":"src/example.nupp","key":"second","hit":true}
{"kind":"bundle-unavailable","timeMs":5,"pid":22,"case":"cli/overlap","entry":"src/other.nupp","reason":"artifact unavailable"}
{"kind":"module-emission","timeMs":6,"pid":22,"case":"cli/shell","entry":"src/example.nupp","lowered":3,"reused":2}
{"kind":"bundle-phase","timeMs":7,"pid":22,"case":"cli/shell","entry":"src/example.nupp","phase":"store","durationMs":500}
{"kind":"unfinished"
JSONL
printf '%s\n' '{"CHANGE":"before-value","SAME":"constant"}' > "$trace/aa.json"
printf '%s\n' '{"CHANGE":"after-value","SAME":"constant"}' > "$trace/dd.json"
printf '%s\n' '{"<root>/package.nupp":"old","C:\\runner\\prefs\\shell.json":"previous"}' > "$trace/bb.json"
printf '%s\n' '{"<root>/package.nupp":"new","C:\\runner\\prefs\\shell.json":"current"}' > "$trace/ee.json"
printf 'one\ntwo' > "$root/before"
printf 'one\ntwo\nthree\n' > "$root/after"

bash "$driver" "$trace" "$root/report" --summary "$root/summary" --restored-cache cache-key \
  --before "$root/before" --after "$root/after" > "$root/stdout"

jq -e '
  .incompleteEvents == 1 and .cases[0].durationMs == 60 and
  .builds == [{pid: 22, case: "cli/shell", operation: "build", durationMs: 3500, compiled: 4, reused: 2,
    phaseMs: {check: 2500, emit: 1000}, workerPid: 11}] and
  .bundleLookups[0].reason == "cold" and .bundleLookups[0].changedInputs == {} and
  .bundleLookups[1].changedInputs == {environment: ["CHANGE"], files: ["<root>/package.nupp", "shell.json"], target: true} and
  .bundleLookups[1].hit and .bundleLookups[1].workerPid == 11 and
  .bundleLookups[2].reason == "artifact unavailable" and (.bundleLookups[2] | has("workerPid") | not) and
  .emissions[0].lowered == 3 and .emissions[0].workerPid == 11 and .bundlePhases[0].durationMs == 500 and
  .sharedCache == {restoredKey: "cache-key", entriesBefore: 2, entriesAfter: 3}
' "$root/report" > /dev/null
report=$(< "$root/report")
[[ $report != *'runner detail'* && $report != *'after-value'* && $report != *'C:\\runner'* ]]
diff -u "$root/stdout" "$root/summary"
diff -u <(printf '%s\n' 'Whole-program cache hits: 1 of 3 lookups.' 'Recorded 1 builds and 3 test cases.' \
  '- check: 2.5 s across builds' '- emit: 1.0 s across builds') "$root/summary"

bash "$driver" "$root/absent" "$root/empty" > /dev/null
jq -e '.incompleteEvents == 0 and .cases == [] and .builds == [] and (has("sharedCache") | not)' \
  "$root/empty" > /dev/null
