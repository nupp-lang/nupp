include "ci-time";

def basename:
  gsub("\\\\"; "/") | split("/") | last;

def records:
  reduce (inputs | [(input_filename | basename), .]) as [$file, $line] (
    {events: [], snapshots: {}, incompleteEvents: 0};
    if $file | endswith(".jsonl") then
      (try ($line | fromjson) catch null) as $event
      | if $event | type == "object" then .events += [$event] else .incompleteEvents += 1 end
    elif $file | test("^[0-9a-f]+[.]json$") then
      .snapshots[$file | rtrimstr(".json")] += [$line]
    else . end
  )
  | .snapshots |= map_values(join("\n"));

def snapshot($snapshots; $identity):
  if $identity and $snapshots[$identity] then $snapshots[$identity] | fromjson else {} end;

def changed_names($snapshots; $component; $before; $after):
  snapshot($snapshots; $before) as $old
  | snapshot($snapshots; $after) as $new
  | (($old | keys) + ($new | keys)) | unique
  | map(select($old[.] != $new[.])
      | if $component == "files" and (startswith("<root>/") | not) then basename else . end)
  | unique;

def changed_inputs($snapshots; $previous; $current):
  reduce ($current | to_entries[] | select(.value != $previous[.key])) as $component (
    {};
    .[$component.key] =
      if $component.key == "environment" or $component.key == "files"
      then changed_names($snapshots; $component.key; $previous[$component.key]; $component.value)
      else true end
  );

def summarize($snapshots):
  reduce (sort_by(.timeMs // 0)[]) as $event (
    {cases: [], builds: [], bundleLookups: [], emissions: [], bundlePhases: [], keys: {}, previous: {}};
    ($event | {pid, case}) as $context
    | ([$event.pid, $event.key] | tojson) as $key
    | if $event.kind == "case" then
        .cases += [$context + {durationMs: ($event.durationMs | decimal(1))}]
      elif $event.kind == "build" then
        $event.timing as $timing
        | .builds += [$context + {
            operation: $event.operation,
            durationMs: ($timing.totalMs | decimal(1)),
            compiled: $timing.compiledModules,
            reused: $timing.reusedModules,
            phaseMs: ($timing.phases | map({key: .name, value: (.durationMs | decimal(1))}) | from_entries)
          }]
      elif $event.kind == "bundle-phase" then
        .bundlePhases += [$context + ($event | {entry, phase, durationMs: (.durationMs | decimal(1))})]
      elif $event.kind == "bundle-unavailable" then
        .bundleLookups += [$context + ($event | {entry, reason, hit: false})]
      elif $event.kind == "module-emission" then
        .emissions += [$context + ($event | {entry, lowered, reused})]
      elif $event.kind == "bundle-key" then
        .keys[$key] = $event
      elif $event.kind == "bundle-lookup" then
        .keys[$key] as $key_event
        | ([$event.entry, $key_event.source] | tojson) as $workload
        | ($key_event.inputs // {}) as $inputs
        | (if $key_event.source and .previous[$workload]
          then changed_inputs($snapshots; .previous[$workload]; $inputs) else {} end) as $changes
        | .bundleLookups += [$context + ($event | {
            entry, key, hit, reason: ((.reason // "") | split(": ")[0]), changedInputs: $changes
          })]
        | if ($inputs | length) > 0 then .previous[$workload] = $inputs else . end
      else . end
  )
  | del(.keys, .previous);

def with_worker($workers):
  ($workers[.case | tojson] // []) as $owners
  | if ($owners | length) == 1 then .workerPid = $owners[0] else . end;

records as $input
| $input.events | summarize($input.snapshots)
| (reduce .cases[] as $case ({}; .[$case.case | tojson] |= ((. // []) + [$case.pid] | unique))) as $workers
| (.builds[], .emissions[], .bundleLookups[], .bundlePhases[]) |= with_worker($workers)
| .incompleteEvents = $input.incompleteEvents
| if $cache then .sharedCache = $cache else . end
