def effective_needs:
  ."mini-linux" as $mini
  | del(."mini-linux")
  | if ."build-linux".result == "skipped" and $mini.result == "success" and $mini.outputs.ready == "true"
    then ."build-linux" = {result: "success"} else . end;

def selected:
  .key != "classify" and .key != "required-ci"
  and any(.value.selectedBy | scan("[^,[:space:]]+"); $selection[.] == true);

def result($name):
  if has($name) and (.[$name] | has("result")) then .[$name].result else "absent" end;

$coverage[0].jobs as $jobs
| if ($coverage | length) != 1 or ($jobs | type) != "object" or ($selection | type) != "object"
  then error("invalid required-ci selection or coverage") else . end
| ($needs | effective_needs) as $effective
| reduce ($jobs | to_entries[] | select(selected) | .key) as $name (
    $effective | with_entries(select(.value.result != "success" and .value.result != "skipped") | .value = .value.result);
    ($effective | result($name)) as $reported
    | if $reported != "success" then .[$name] = $reported else . end
  )
