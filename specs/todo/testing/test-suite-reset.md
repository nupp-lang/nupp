---
category: Testing
---

# Test suite reset

The suite is how the new core is judged, and today it is too large, too
slow and mostly Lua. This spec gives every suite a disposition, builds a
conformance suite in Nupp from the rewrite contracts, holds each suite to a
time budget, and ports the runner to Nupp, so the suite that judges the
rewrite is smaller, faster and written in the language it tests.

```sh
./bin/nupp test --group=conformance
./bin/nupp test --budgets
```

## Requirements

- Record a disposition for every suite: keep, port, merge, retire now, or
  retire with the phase that deletes what it tests.
- Build a conformance suite in Nupp that covers every section of the
  rewrite contracts, runs in-process, and says which section each case
  covers.
- Give every suite a time budget the runner enforces, so a slow suite
  fails where it is added rather than costing every later run.
- Start a process in a test only when the test is about the CLI or the
  process boundary, as [AGENTS.md](../../../AGENTS.md#testing) says.
- Replace enumerating and duplicate tests with table or property tests.
- Port the test runner, its scheduler, cache and helpers to Nupp, keeping
  `nupp test`'s options and `--json` output.
- Keep `scripts/test-changed`, the CI change classifier and
  `.github/ci-coverage.json` in agreement with the suites that remain.
- Fast checks that replace review on compiler PRs, each within 60 s.

## Design

### Suite today

Measured on `main` at `508ec94bc`:

| Tests | Files | Lines |
| --- | ---: | ---: |
| Lua | 630 | 226,495 |
| Nupp | 662 | 61,963 |

Lua is 78% of the test code. By directory, `tests/compiler/` holds 97,843
lines of Lua in 183 files (33,079 in `check/`, 26,434 in `pe/`, 15,723 in
`project/`), `tests/tools/` 37,367, `tests/stdlib/` 26,544, `tests/core/`
15,642, `tests/integration/` 10,156, `tests/helpers/` 4,645 and the 71
top-level suites 34,174. The runner is Lua too: `run.lua` (4,920
lines), `groups.lua` (899), `cache.lua` (711) and `deal.lua` in
`tests/`.

- 140 Lua test files and 32 Nupp test files call `io.popen`,
  `os.execute` or a process spawn. Some test the CLI; the inventory finds
  out how many.
- 147 Lua test files call `setmetatable`, `getmetatable`, `rawget` or
  `rawset`, which the language core retires.
- A full `--fresh --jobs=6` run on 12 December 2026 passed 5,728 tests in
  2,163 s on the M5 Pro
  ([edge-keyed cache measurements](../../../bench/compile-cache/results.md)).
- The suite timing record of a full run on 8 December 2026 holds 430
  suites. The ten slowest take 21% of the recorded time, the 25 slowest
  36%, the 50 slowest 55% and the 100 slowest 76%. The slowest are
  `bundletest`, `bundleschedulertest`, `builtinclosuretest`,
  `programgraphtest` and `bundlethreadtest`.

The concentration is the opportunity: budgets on the slowest hundred
suites recover most of the time, and the triage removes most of the code.

### Triage record

`tests/triage.nupp` lists every suite by its file stem with one
disposition and a one-line reason, as text lines of
`suite | disposition | target | reason` rather than constructors, so the
runner reads a suite's disposition without compiling the module:

| Disposition | Meaning |
| --- | --- |
| `keep` | Already Nupp, in-process, within budget, and tests behavior the rewrite keeps |
| `port` | Tests kept behavior; rewritten in Nupp as direct calls |
| `merge` | Duplicates or enumerates what another suite covers; folded into the named suite as a table or property test |
| `retire` | Tests Lua semantics, `.lua` input, metatables, or a Lua library's parity; deleted in this spec |
| `retire-with` | Tests code a later phase deletes, such as `pe/evaluate.nupp` or the untyped bytecode; kept until that phase and deleted with the code, naming the member spec that deletes it |

A suite that tests the route being deleted is never ported: porting it
would spend work on code with a scheduled deletion. A Nupp suite that
starts a process a direct call can replace, or takes more than 60 s, is
`port` rather than `keep`. `suitetriagetest`
holds the record to the tree in-process: every suite on disk is listed,
every listed suite exists, and no `retire` suite remains once the port
phase lands.

### Conformance suite

`tests/conformance/` holds one directory per contract under
[the rewrite contracts](../planning/rewrite-core.md#contracts), each with
one suite for that contract and at least one case for each of its
sections. A suite per section would compile about ninety suites, at a
second or two each on the hosted runner, which the 60 s budget cannot
hold. Each case names the section it covers:

```nupp
local conformance = require("tests.helpers.conformance")

conformance.case("language-core#arithmetic-and-conversion", "integer overflow traps", function(): nil
    conformance.traps("local x: i32 = 2147483647\nlocal y: i32 = x + 1\nreturn y\n")
end, {pending = "core-interpreter"})

return conformance.suite()
```

- Cases run in-process in the shared lane. The whole suite's budget is
  60 s on the hosted Linux arm64 runner.
- A case compiles and runs its programs with the compiler the running core
  carries, under the rules a project check applies. A refusal is checked
  against an accepted program one change away, so a program refused for
  another reason does not count.
- `conformancecoveragetest` checks that every section heading of every
  contract has at least one case and that every case's anchor exists.
  Headings that record reasoning rather than a rule, `Rejected
  alternatives`, `Sources` and `Changes to existing records`, take none.
- A case the current core cannot pass yet carries the member spec that
  makes it pass, as `pending = "core-interpreter"`. It runs and is
  reported as skipped with that member spec while it fails. The pending
  list only shrinks: a pending case that passes fails until its mark is
  removed, and `conformancecoveragetest` prints the pending count by
  member spec.

### Time budgets

Each suite has a time budget, kept in `tests/budgets.nupp` beside the
runner's configuration. A suite is measured by the time the runner
records for it on the hosted Linux arm64 runner, loading included, since
a shared process gives no per-suite CPU time:

| Lane | Default budget |
| --- | --- |
| Shared | 1 s |
| Shell and isolated | 10 s |
| Declared with a reason | Up to 60 s, the compiler checks' limit |

A declared budget is 1.6 times the suite's measured time, rounded up,
so the slack is not spent on the runner's noise. A run reports each
suite over budget, `--budgets` prints the table with each suite's last
time, and a scheduled or dispatched run on the reference runner fails a
suite the triage record keeps when its cases alone run more than 25% over
the budget it declares. Loading is reported and fails nothing, since it
varies with the compile cache a run starts from: `pooltest` took 5.6 s in
one hosted run and 40.2 s in another, with 1.5 s of cases. A suite over its lane's default budget is reported, the slowest
first, and fails nothing: nobody measured that default for the suite, so
going over it says the suite needs work or a declared budget, not that it
got slower.
A pull request or merge queue run only reports it: one suite's time on a
hosted runner varies severalfold from run to run with the compile cache
it starts from, and a failure there would drop the queue for that noise. A suite marked to port, merge
or retire is reported but does not fail: it is rewritten or deleted
rather than held to a budget it was not written for, and it meets its
budget when the port phase rewrites it. Splitting a suite into shards does not raise its
budget; the budget is the sum. The eventual target for the whole suite is a
fresh `--jobs=6` run under 600 s, from 2,163 s on the M5 Pro, and no phase
waits on it.

### Process starts

`testprocesslinttest` scans every suite for process starts: `io.popen`,
`os.execute`, the process library, and the helpers under `tests/helpers/`
that reach them. A suite may start one only if it is on the CLI
allowlist in `tests/groups.nupp`, each entry naming the boundary it
tests: argument parsing, exit codes, stdout and stderr, or signals. The
lint reports each suite outside the allowlist with its count of starts
and fails when more suites start one than the ceiling recorded beside
the allowlist. The ceiling only falls, and reaches zero in the port
phase.

### Table and property tests

A suite whose cases differ only in their inputs becomes one table test,
and a suite that enumerates programs becomes a property test over
generated programs with a fixed seed recorded in the failure. `nupp
duplicates` over `tests/` reports no repeated block of 20 lines or more
that a shared helper or a table would remove.

### Review checks

Each check is one file under `tests/compiler/checks/` with its command,
its floor of cases and the paths that select it, runs in its own CI leg,
stops itself at 60 s and fails below its floor. Checks of the kept
checker, project model and tooling move as they are. Checks of the core
being replaced are rewritten by the member specs that build the new
core, which list them.

`.github/scripts/run-compiler-check.lua` starts a check's command, kills
it at 60 s and fails it when it was killed, exited non-zero, overran or
completed fewer cases than its floor, listing the cases it did not
reach. `tests/compiler/checks/budget.nupp` is the side inside the
command, which stops starting cases at 50 s. The classifier lists the
check files and makes a leg of each one a change selects, so adding a
check is adding its file.

The one kept check is the formatter fuzz, `fmtfuzz`, which moved out of
the ordinary lanes. The `Differential` job and `pecappeddifferentialtest`
check the graph stage's option sets, `pedifferentialtest` the core-form
route, `pegraphpassestest` the untyped bytecode's graphs, and `loadhostile`
the untyped chunk format, all of which member specs delete.

The deleted `compiler-checks` spec's open tasks go as follows:

| Task | Goes to |
| --- | --- |
| `compiler-checks-limit` | Built here: the runner, the budget and the legs. The `Differential` job goes in core-interpreter's `interp-random-programs`. |
| `compiler-checks-seeds`, `compiler-checks-programs` | core-interpreter, `interp-random-programs`: generated programs, owners, unsigned words and native widths on the new interpreter, against independent results, seeded by the head commit. |
| `compiler-checks-hostile` | core-interpreter, `interp-hostile-images`: altered images holding every opcode the verifier admits. Chunk admission goes with the untyped bytecode. |
| `compiler-checks-passes` | optimizing-tier, `opt-pass-check`: random tier 2 graphs before and after each pass, and through each backend's lowering. |
| `compiler-checks-warm` | incremental-core, `incr-warm-check`: a warm check against a fresh one after random edits. It holds the project model the query engine replaces. |
| `compiler-checks-rows` | Here, `suite-reset-check-rows`, for the exports, deleted names and deleted cases rows. The processes row is not needed: `testprocesslinttest` holds every suite's process starts to its allowlist. |
| `compiler-checks-reach` | Not needed. Its fit was to be measured on `pe/evaluate.nupp` and `backend/allocate.nupp`, which optimizing-tier and owned-backend-arm64 delete, `nupp test --coverage` records no file of this repository, and it served ending review, which has ended. |
| `compiler-checks-old-bugs` | Not needed. Its patches put back bugs in the partial evaluator, the graph passes and chunk admission, which member specs delete, to prove the checks before review ended. `incr-warm-check` puts back #808's two stale checks. |
| `compiler-checks-review-paths` | Not needed. [AGENTS.md](../../../AGENTS.md#work-loop-sessions) waives review for every PR into `main`, so no workflow decides which PRs need one. |

### Runner

The runner moves to Nupp under `src/nupp/tools/test/`, keeping every
`nupp test` option, `--json` and `--schema`, the lanes, the group and
scope selection, passing-result reuse and the timing record. Its
scheduler keeps balancing shards from recorded times. `scripts/worktree`
seeds the new timing record path, and `scripts/test-changed` and
`.github/scripts/classify-changes.lua` select suites from the same
configuration the runner reads. `cichangeclassifiertest` and
`testcachetest` hold the classifier, the cache and
`.github/ci-coverage.json` to one account.

The runner reads `.lua` suites only for those the triage record marks
`retire-with`. Each such suite leaves with the phase that deletes its
code, so the last `.lua` test goes with the last deletion. The other Lua
files under `tests/` are the `tests/compiler/pe/` harness, which goes with
its suites; `nupp.lua` manifests, which `editions-and-migration` replaces;
and five files a test loads because plain Lua is its subject.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_suite_reset_inventory["suite-reset-inventory Record a disposition and budget for every suite"]
    suite_reset_triage_record["suite-reset-triage-record Write the triage record"]
    suite_reset_budgets["suite-reset-budgets Enforce a time budget for every suite"]
    suite_reset_process_lint["suite-reset-process-lint Report process starts in tests"]
  end
  subgraph phase_suite_reset_conformance["suite-reset-conformance Build the conformance suite"]
    suite_reset_conformance_harness["suite-reset-conformance-harness Add the conformance harness"]
    suite_reset_conformance_cases["suite-reset-conformance-cases Cover every contract section"]
  end
  subgraph phase_suite_reset_port["suite-reset-port Retire, port and merge the suites"]
    suite_reset_retire["suite-reset-retire Delete the retired suites"]
    suite_reset_port_kept["suite-reset-port-kept Port the kept Lua suites to Nupp"]
    suite_reset_merge["suite-reset-merge Merge duplicate and enumerating suites"]
    suite_reset_process_starts["suite-reset-process-starts Remove process starts outside the CLI"]
    suite_reset_review_checks["suite-reset-review-checks Take over the compiler checks"]
    suite_reset_check_rows["suite-reset-check-rows Add the exports, deleted names and deleted cases rows"]
  end
  subgraph phase_suite_reset_runner["suite-reset-runner Port the runner to Nupp"]
    suite_reset_runner_port["suite-reset-runner-port Port the runner, scheduler, cache and helpers"]
    suite_reset_lua_remaining["suite-reset-lua-remaining Limit Lua suites to the scheduled deletions"]
  end
  suite_reset_triage_record --> suite_reset_budgets
  suite_reset_budgets --> suite_reset_process_lint
  suite_reset_process_lint --> suite_reset_conformance_harness
  suite_reset_conformance_harness --> suite_reset_conformance_cases
  suite_reset_conformance_cases --> suite_reset_retire
  suite_reset_conformance_cases --> suite_reset_port_kept
  suite_reset_conformance_cases --> suite_reset_merge
  suite_reset_conformance_cases --> suite_reset_process_starts
  suite_reset_conformance_cases --> suite_reset_review_checks
  suite_reset_conformance_cases --> suite_reset_check_rows
  suite_reset_retire --> suite_reset_runner_port
  suite_reset_port_kept --> suite_reset_runner_port
  suite_reset_merge --> suite_reset_runner_port
  suite_reset_process_starts --> suite_reset_runner_port
  suite_reset_review_checks --> suite_reset_runner_port
  suite_reset_check_rows --> suite_reset_runner_port
  suite_reset_runner_port --> suite_reset_lua_remaining
```
<!-- /task-graph -->

## Tasks

- [x] `suite-reset-inventory` Record a disposition and budget for every suite (**PHASE**)
  - [x] `suite-reset-triage-record` Write the triage record
    - `tests/triage.nupp` lists every suite under `tests/` with one disposition from [Triage record](#triage-record) and a reason, and every `retire-with` entry names the member spec that deletes its code.
    - `suitetriagetest` fails in-process when a suite on disk is unlisted or a listed suite is missing.
  - [x] `suite-reset-budgets` Enforce a time budget for every suite
    - Every suite has a budget from [Time budgets](#time-budgets), and a suite with a declared budget gives its reason.
    - A run reports each suite over budget, `./bin/nupp test --budgets` prints each suite's budget and last time, and a scheduled or dispatched run on the hosted Linux arm64 runner fails a suite the triage record keeps when it is more than 25% over its budget, where a pull request or merge queue run only reports it.
  - [x] `suite-reset-process-lint` Report process starts in tests
    - `testprocesslinttest` reports each process start in a suite outside the CLI allowlist, and the allowlist names the boundary each entry tests.
- [x] `suite-reset-conformance` Build the conformance suite (**PHASE**)
  - [x] `suite-reset-conformance-harness` Add the conformance harness
    - `tests/helpers/conformance.nupp` runs cases in-process in the shared lane, each naming a contract section anchor, and supports `pending` with the member spec that makes a case pass.
    - `conformancecoveragetest` fails when a contract section has no case or a case names an anchor that does not exist.
  - [x] `suite-reset-conformance-cases` Cover every contract section
    - Every section of the five rewrite contracts has at least one case under `tests/conformance/`, and the whole suite runs within 60 s on the hosted Linux arm64 runner.
    - Every case the current core fails is `pending`, and the report lists the pending count by member spec.
- [ ] `suite-reset-port` Retire, port and merge the suites (**PHASE**) (**PARALLEL**)
  - [x] `suite-reset-retire` Delete the retired suites
    - No suite marked `retire` remains under `tests/`, and the triage record lists none.
  - [x] `suite-reset-port-kept` Port the kept Lua suites to Nupp
    - Every suite marked `port` is a Nupp suite of direct calls within its budget, and the Lua original is deleted.
  - [x] `suite-reset-merge` Merge duplicate and enumerating suites
    - Every suite marked `merge` is folded into its named suite as a table or property test, and `./bin/nupp duplicates tests` reports no repeated block of 20 lines or more that a helper or table would remove.
  - [x] `suite-reset-process-starts` Remove process starts outside the CLI
    - `testprocesslinttest` reports zero process starts outside the CLI allowlist.
  - [x] `suite-reset-review-checks` Take over the compiler checks
    - Every check of the kept checker, project model and tooling is a file under `tests/compiler/checks/` that stops at 60 s and fails below its floor, as [Review checks](#review-checks) says.
    - Each open task of `compiler-checks` is a task here, is listed by the member spec that rewrites it for the new core, or is recorded here as not needed with the reason.
  - [x] `suite-reset-check-rows` Add the exports, deleted names and deleted cases rows
    - `scripts/author-checks` fails a name a change exports from a module under `src/nupp/` that nothing outside the module names, a file or suite the change deletes that `scripts/` or `.github/` still names, and a test case the change deletes that the PR body names with neither its replacement nor a reason. A case deleted with a suite the triage record retires or merges needs no line.
    - `authorcheckstest` covers each row with a fixture that passes, one that fails and one whose problem is on the base, and each row stops within its 60 s bound.
- [ ] `suite-reset-runner` Port the runner to Nupp (**PHASE**)
  - [x] `suite-reset-runner-port` Port the runner, scheduler, cache and helpers
    - Door: one-way: the runner's configuration moves from `tests/groups.lua` to a Nupp module that the CI classifier and `scripts/test-changed` read.
    - `tests/run.lua`, `tests/groups.lua`, `tests/cache.lua`, `tests/deal.lua` and `tests/helpers/*.lua` are replaced by Nupp modules, and every `nupp test` option, `--json` and `--schema` behave as before on the runner's own tests.
    - `scripts/worktree` seeds the new timing record, and `cichangeclassifiertest` and `testcachetest` pass against `.github/ci-coverage.json`.
  - [ ] `suite-reset-lua-remaining` Limit Lua suites to the scheduled deletions
    - Every `.lua` file under `tests/` belongs to a suite marked `retire-with`, is a `nupp.lua` manifest or is Lua input that `suitetriagetest` names, and the runner refuses a `.lua` suite the triage record does not mark so.
    - The phase PR records the time of a fresh `./bin/nupp test --jobs=6` run beside the eventual target of 600 s.
