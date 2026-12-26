def selected:
  .key != "classify" and .key != "required-ci"
  and any(.value.selectedBy | scan("[^,[:space:]]+"); $selection[.] == true);

def result($name):
  if has($name) and (.[$name] | has("result")) then .[$name].result else "absent" end;

$coverage[0].jobs as $jobs
| if ($coverage | length) != 1 or ($jobs | type) != "object" or ($selection | type) != "object"
  then error("invalid required-ci selection or coverage") else . end
| reduce ($jobs | to_entries[] | select(selected) | .key) as $name (
    $needs | with_entries(select(.value.result != "success" and .value.result != "skipped") | .value = .value.result);
    ($needs | result($name)) as $reported
    | if $reported != "success" then .[$name] = $reported else . end
  )
