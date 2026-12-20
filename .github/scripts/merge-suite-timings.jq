def durations:
  if type == "object"
  then with_entries(select(.value | type == "number" and isfinite and . > 0 and . <= 86400000))
  else {} end;

def timing_record:
  if type == "object" then . else {} end
  | {
      suites: (.suites | durations),
      cases: (.cases | if type == "object" then map_values(durations) else {} end)
    };

def changed($baseline):
  with_entries(select(.value != $baseline[.key]));

def delta($baseline):
  {
    suites: (.suites | changed($baseline.suites)),
    cases: (.cases | with_entries(
      .key as $suite | (.value |= changed($baseline.cases[$suite])) | select(.value | length > 0)
    ))
  };

if $mode == "merge" then
  reduce (inputs | timing_record) as $record (
    {suites: {}, cases: {}};
    {suites: (.suites + $record.suites), cases: (.cases * $record.cases)}
  )
elif $mode == "delta" then
  [inputs | timing_record] | .[0] as $baseline | .[1] | delta($baseline)
else
  input | timing_record | .suites | length
end
