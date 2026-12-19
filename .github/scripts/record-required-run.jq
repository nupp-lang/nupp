def epoch:
  if . == null or . == "" then null else fromdateiso8601 end;

def tenth:
  . as $value
  | (. * 10) as $scaled
  | ($scaled | floor) as $below
  | if $scaled == $below + 0.5 then
      # Preserve the previous rounding at decimal boundaries. The fused
      # operation retains which side of the boundary the input was on.
      fma($value; 10; -$scaled) as $residual
      | if $residual > 0 or ($residual == 0 and $below % 2 != 0)
        then ($below + 1) / 10 else $below / 10 end
    else ($scaled | round) / 10 end;

def utc:
  floor as $second
  | ((. - $second) * 1000000 | floor) as $microseconds
  | ($second | strftime("%Y-%m-%dT%H:%M:%S"))
    + (if $microseconds == 0 then "" else "." + ("000000" + ($microseconds | tostring))[-6:] end)
    + "+00:00";

def elapsed($start; $end):
  if $start == null or $end == null then null else ($end - $start) | tenth end;

def failed:
  . != null and . != "success" and . != "skipped";

def critical_job:
  reduce (.[] | select(.completed_at and .conclusion != "skipped" and .name != "required-ci")) as $job
    (null; if . == null or ($job.completed_at | epoch) > (.completed_at | epoch) then $job else . end)
  | .name;

def job_timing:
  (.started_at | epoch) as $start
  | (.completed_at | epoch) as $end
  | (.conclusion != "skipped" and $start != null) as $eligible
  | {
      name,
      conclusion,
      labels: (if has("labels") then .labels else [] end),
      createdAt: .created_at,
      startedAt: .started_at,
      completedAt: .completed_at,
      queueSeconds: (if $eligible then elapsed((.created_at | epoch); $start) else null end),
      seconds: (if $eligible then elapsed($start; $end) else null end),
      runnerMinutes: (if $eligible and $end != null then ($end - $start) / 60 | tenth else null end),
      steps: [(.steps // [])[] | {name, conclusion, seconds: elapsed((.started_at | epoch); (.completed_at | epoch))}]
    };

if ($run | length) != 1 or ($pages | length) != 1 then error("expected one API response") else . end
| $run[0] as $run
| [$pages[0][] | (.jobs // [])[]] as $jobs
| (($jobs | map(select(.conclusion != "skipped") | .started_at | epoch | select(. != null)) | min)
    // ($run.run_started_at | epoch)) as $start
| ($jobs | critical_job) as $critical
| ($jobs | map(job_timing)) as $timings
| now as $now
| {
    repository: env.GITHUB_REPOSITORY,
    runId: env.GITHUB_RUN_ID,
    runAttempt: env.GITHUB_RUN_ATTEMPT,
    workflow: env.GITHUB_WORKFLOW,
    event: env.GITHUB_EVENT_NAME,
    ref: env.GITHUB_REF,
    revision: env.GITHUB_SHA,
    createdAt: $run.created_at,
    workflowStartedAt: $run.run_started_at,
    startedAt: ($start | if . then utc else null end),
    criticalJob: $critical,
    recordedAt: ($now | utc),
    queueSeconds: elapsed(($run.created_at | epoch); $start),
    executionSeconds: elapsed($start; $now),
    selection: $selection,
    jobs: $timings,
    failedSteps: [$timings[] | select(.conclusion | failed)
      | .name as $job | .steps[] | select(.conclusion | failed)
      | {job: $job, step: .name, conclusion}],
    runnerMinutes: ($timings | map(.runnerMinutes | select(. != null)) | add | if . then tenth else null end),
    conclusion: (if any($jobs[]; .conclusion | failed) then "failure" else "success" end)
  }
