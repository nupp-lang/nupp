---
category: Testing
---

# Checks that replace review on compiler PRs

## Design

Every compiler PR waits for an adversarial review. The goal is to stop
requiring one, by moving what those reviews find into checks. On 20
blocked compiler, runtime and build PRs from
[#692](https://github.com/nupp-lang/nupp/pull/692) to
[#814](https://github.com/nupp-lang/nupp/pull/814), and the 20 PRs merged
from [#829](https://github.com/nupp-lang/nupp/pull/829) to
[#861](https://github.com/nupp-lang/nupp/pull/861), reviews raised 75
blocking findings. Fifteen were wrong results, crashes, leaks or memory
safety, and 13 were behavior no test held. The
[author checks](../../done/testing/author-checks.md#design) already own
most of the text findings. This spec adds the rest.

### Sixty seconds

No check here may take more than 60 seconds. This is a condition for
adding one, not a target:

- The 60 s is the check's whole wall time on the hosted Linux arm64
  runner, from the start of its command to its exit. Loading modules,
  building a harness and making the expected answers all count. Only
  starting the runner, the checkout and restoring the built compiler do
  not.
- Each check stops itself at 60 s and lists what it did not reach. It
  also fails when it ran fewer cases than a floor kept beside its cases,
  so a check that slowed to nothing is not a pass.
- The PR that adds a check gives its measured time from three CI runs. A
  check any of them shows over 60 s is made smaller or is not added.
- There is no longer form for the nightly run. A check that needs one to
  be useful does not fit this spec.
- The checks run beside each other after `build-linux`, each in a leg of
  its own, and only when a change touches the compiler, the runtime or
  the tests they read.

Times today, from merge queue run
[49553287922](https://github.com/nupp-lang/nupp/actions/runs/49553287922):

| What | Seconds | What it says |
| --- | --- | --- |
| `pedifferentialtest`, 300 programs | 29, of which 10 is loading | Random programs fit. |
| `pegraphpassestest` | 32, nearly all loading | The pass check has about 25 s for graphs. |
| `projectinvalidationtest` | 16 | Checking a small project again fits. The number of edits is to be measured. |
| `Differential`'s test step | 393 | Its 60 s cap leaves out its setup. It does not fit. |

The `Differential` test step took 261 to 409 s in the six runs measured
on 2026-12-15. Its graph-stage programs also run in `pegraphstagetest`,
and its chunks and module instances in `pechunktest`, so it repeats them.
Both of the latter compare against `functiongraph`, which
`derived-aot-delete` in the
[partial-evaluation compiler](../compiler/partial-evaluation-compiler.md#tasks)
removes. The random programs below replace the job.

### What has to be true first

- The nightly run's macOS core guest legs fail because
  `tests/core/guests/inventory.json` lacks cases that pass, such as
  `guest:peCasts:normal`, and because `unit:harness` fails. Those legs
  are the only place CI runs the whole guest catalog, `loadhostile`
  included.
- `pedifferentialtest` starts at seed 1 in every run, so CI has only ever
  run the same 300 programs.
- Its independent oracle, reference Lua 5.5, is skipped in CI. No
  workflow sets `NUPP_LUA_REFERENCE`.

### Random programs

`tests/compiler/pe/generator.lua` makes integers, floats, Booleans, loops
and calls. The evaluator bugs reviews found were elsewhere. The generator
gains:

- records that own, with a `close` that logs its id, in `do` blocks,
  loops, early returns, `break`, moves and the second or later result of
  a call;
- `uint64` values and literals above the largest int64;
- native units whose variables and fields are 8 to 64 bits wide, signed
  and unsigned, and are written from more than one width.

The Lua twin renders an owner as a `<close>` local whose `__close` logs
the same id, and a move clears its flag. Lua then says independently
which owners close, once each, and in what order. Lua integers have no
unsigned form, so the twin spells `uint64` order, division and text with
`math.ult` and integer arithmetic. Lua has no native units: interpretation
is their oracle.

A clean refusal is counted and is not a failure when the construct is
listed as refused. A fault raised inside the compiler always fails.

On a pull request the first seed comes from the head commit, so each push
runs new programs, and the report prints it. A merge group runs the
committed corpus and the pull request's own seed, so the queue never
fails on a program the pull request did not run. A failure is shrunk and
printed as a corpus file. An old bug a new seed finds is fixed or is
skipped with a written reason, as `differentialskips.lua` does today.

This would have caught the second result never released in
[#720](https://github.com/nupp-lang/nupp/pull/720), the late release in
[#728](https://github.com/nupp-lang/nupp/pull/728), the unsigned results
in [#781](https://github.com/nupp-lang/nupp/pull/781) and the faults in
[#806](https://github.com/nupp-lang/nupp/pull/806) and
[#814](https://github.com/nupp-lang/nupp/pull/814).

### Each pass, before and after

The check makes small random native graphs, runs each with
`graphrun.lua`, applies one pass of the graph stage, or the owned
backend's rewrite of a native graph, and runs it again. The answer and
the memory must match. The graphs include blocks that branch to
themselves, a store after the load a pass carries, and words with bits
set above a mask. Both miscompiles of #781 that were found only by
reading have those shapes. Seeds work as they do for programs.

### Warm against cold

The check writes a project of a few small modules in memory, applies
random edits, and after each compares the warm check's diagnostics with
those of a fresh one. The edits rename a field, change a field's type,
swap a type for another module's of the same name, and add or drop an
import, at one to three modules' distance from the reader. Both bugs of
[#808](https://github.com/nupp-lang/nupp/pull/808) are such edits.

### Hostile chunks for every opcode

`loadhostile` alters one chunk, so it says nothing of an opcode that
chunk lacks, and it runs only on the nightly Mac. A suite on Linux loads
chunks that between them hold every opcode `chunkadmission` admits. For
each operand it tries the values just inside and just outside its bound.
Each altered chunk is refused, or it runs and the program goes on. An
admitted opcode with no chunk fails by name, so a new opcode cannot land
without one. The forged heap header of
[#796](https://github.com/nupp-lang/nupp/pull/796) was such an opcode.

### Branches no test reaches

Disabling each changed branch and running its tests again would need a
build or a suite run for each branch, which cannot fit in 60 s. The check
asks the cheaper question: did a test take the branch at all?

- It compiles only the changed modules with a counter on each branch the
  change adds or edits, and runs the cases the change adds or edits once.
- A branch side no case took is a `fail` that names the line, unless the
  line above says `-- reached-by: SUITE/CASE`, which the check then runs,
  or `-- unreached: REASON`.

It finds the untested guard of
[#831](https://github.com/nupp-lang/nupp/pull/831) and the untested
`base` of [#852](https://github.com/nupp-lang/nupp/pull/852). It does not
find a test that takes a branch and checks nothing. `nupp test
--coverage` records no file of this repository today, so this is the
check most likely not to fit, and the first task is to find out.

### Smaller rows

These join `scripts/author-checks`, need no compiler and take seconds:

- **Processes.** A test line the change adds that calls `os.execute` or
  `io.popen` needs `-- process: REASON` above it.
- **Exports.** A name the change exports from a module under `src/nupp/`
  is named outside that module, tests aside.
- **Deleted names.** A file or suite the change deletes is not still
  named in `scripts/`, `.github/`, `AGENTS.md` or `.agents/`.
- **Deleted cases.** A test case the change deletes is named in the PR
  body with the case that replaces it or the reason none does.

### Ending review

Before review ends, the bugs go back. Each of these is put into a scratch
branch alone, and the named check must fail: one each from #720, #728,
#796, #806 and #814, and the two stale checks of #808 and three
miscompiles of #781. A check that misses its bug is not done.

After that a PR that changes only the compiler, the runtime, build
tooling and their tests needs no review. A review stays required for:

- a change to a check itself: `scripts/authorchecks/`, the generators,
  the skip lists, the floors, the classifier or `compiler.yml`. Six of
  the last 21 findings were faults in new checks;
- a change to what the loader admits from a chunk a program made;
- a spec PR, and a PR that opens a one-way door.

The ruleset keeps its `review` context, so it does not change. A workflow
posts `review` as passed, with "No review needed" and the reason, when no
changed path is on that list and the `Doors` row flagged nothing. The
list is read from the base commit, so a PR cannot take itself off it.

What these checks do not catch reliably: the missing collector root and
the Windows stack memory of
[#775](https://github.com/nupp-lang/nupp/pull/775), the library pin of
#781, a false claim in prose or a benchmark write-up, and a task that was
the wrong one to build.

### Doors this spec opens

None. The checks, their markers, seeds, floors and the list of reviewed
paths are read only by this repository's own hook, CI and tests.

### Landing

The spec is in no stage, as author-checks is: it changes only checks, and
no gate waits on it. Its row in the
[landing order](../planning/rewrite-nupp.md#design) is added once
[#854](https://github.com/nupp-lang/nupp/pull/854), which rewrites that
table, has landed.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_compiler_checks_ready["compiler-checks-ready Make the checks that exist run, vary and fit"]
    compiler_checks_nightly["compiler-checks-nightly Make the nightly core guest legs pass"]
    compiler_checks_seeds["compiler-checks-seeds Run new programs and the reference interpreter"]
    compiler_checks_limit["compiler-checks-limit Hold a check to 60 s of wall time"]
  end
  subgraph phase_compiler_checks_generated["compiler-checks-generated Compare generated programs, graphs, edits and chunks"]
    compiler_checks_programs["compiler-checks-programs Generate owners, unsigned words and native widths"]
    compiler_checks_passes["compiler-checks-passes Run random graphs before and after each pass"]
    compiler_checks_warm["compiler-checks-warm Compare a warm check with a fresh one after random edits"]
    compiler_checks_hostile["compiler-checks-hostile Load altered chunks that hold every admitted opcode"]
  end
  subgraph phase_compiler_checks_change["compiler-checks-change Check what a change adds and deletes"]
    compiler_checks_reach["compiler-checks-reach Fail a changed branch no test takes"]
    compiler_checks_rows["compiler-checks-rows Add the processes, exports, deleted names and deleted cases rows"]
  end
  subgraph phase_compiler_checks_end_review["compiler-checks-end-review Prove the checks and stop requiring review"]
    compiler_checks_old_bugs["compiler-checks-old-bugs Put the old bugs back"]
    compiler_checks_review_paths["compiler-checks-review-paths Require review only where the design keeps it"]
  end
  compiler_checks_nightly --> compiler_checks_seeds
  compiler_checks_seeds --> compiler_checks_limit
  compiler_checks_limit --> compiler_checks_programs
  compiler_checks_limit --> compiler_checks_passes
  compiler_checks_limit --> compiler_checks_warm
  compiler_checks_limit --> compiler_checks_hostile
  compiler_checks_programs --> compiler_checks_reach
  compiler_checks_passes --> compiler_checks_reach
  compiler_checks_warm --> compiler_checks_reach
  compiler_checks_hostile --> compiler_checks_reach
  compiler_checks_reach --> compiler_checks_rows
  compiler_checks_rows --> compiler_checks_old_bugs
  compiler_checks_old_bugs --> compiler_checks_review_paths
```
<!-- /task-graph -->

## Tasks

- [ ] `compiler-checks-ready` Make the checks that exist run, vary and fit (**PHASE**)
  - [ ] `compiler-checks-nightly` Make the nightly core guest legs pass
    - `tests/core/guests/inventory.json` lists every guest case that passes, and `unit:harness` passes or is listed with its reason.
    - The eight `macOS arm64 / core guests` legs pass on a dispatched run, linked from the PR body.
  - [ ] `compiler-checks-seeds` Run new programs and the reference interpreter
    - On a pull request `pedifferentialtest` takes its first seed from the head commit and prints it. A merge group runs the committed corpus and the pull request's seed.
    - CI sets `NUPP_LUA_REFERENCE` to a Lua 5.5 pinned by digest, and the suite fails in CI when the reference does not run.
  - [ ] `compiler-checks-limit` Hold a check to 60 s of wall time
    - One runner starts each check, stops it at 60 s from the start of its command, prints what it did not reach, and fails it under its floor of cases.
    - The checks run in legs after `build-linux`, `required-ci` requires them, and `cichangeclassifiertest` and `.github/ci-coverage.json` cover them.
    - The random programs run in the first leg, the `Differential` job is removed, and every chunk, module instance and graph-stage program it ran still runs in `pechunktest` or `pegraphstagetest`.
    - A test covers the stop, the list and the floor in process, with a stand-in clock.
    - The PR body gives the leg's time in three CI runs, each at most 60 s.
- [ ] `compiler-checks-generated` Compare generated programs, graphs, edits and chunks (**PHASE**)
  - [ ] `compiler-checks-kinds` Generate the cases reviews found bugs in (**PARALLEL**)
    - [ ] `compiler-checks-programs` Generate owners, unsigned words and native widths
      - `generator.lua` makes each construct the design lists, and the Lua twin logs the same closes in the same order.
      - A fault inside the compiler fails, and a refusal fails unless its construct is listed as refused.
      - The PR body gives the check's time in three CI runs, each at most 60 s, and the number of programs each ran.
    - [ ] `compiler-checks-passes` Run random graphs before and after each pass
      - Every pass `graphpasses` runs and the owned backend's native graph rewrites are each applied alone, on graphs of the shapes the design lists.
      - The PR body gives the check's time in three CI runs, each at most 60 s, and the number of graphs each ran.
    - [ ] `compiler-checks-warm` Compare a warm check with a fresh one after random edits
      - Each kind of edit the design lists runs at one, two and three modules' distance, in process.
      - The PR body gives the check's time in three CI runs, each at most 60 s, and the number of edits each ran.
    - [ ] `compiler-checks-hostile` Load altered chunks that hold every admitted opcode
      - The suite reads the admitted opcodes from the generated opcode table and fails by name on one no chunk holds.
      - Each operand is tried at its bound and one past it, on Linux.
      - The PR body gives the check's time in three CI runs, each at most 60 s.
- [ ] `compiler-checks-change` Check what a change adds and deletes (**PHASE**)
  - [ ] `compiler-checks-reach` Fail a changed branch no test takes
    - The PR body gives the time to compile and run `src/nupp/compiler/pe/evaluate.nupp` and `src/nupp/compiler/s0/allocate.nupp` with counters. When either cannot fit in 60 s, the check is not added, and the design records the times.
    - When it fits, `authorcheckstest` covers a side no case took, both markers and a change with no branch, and three CI runs take at most 60 s each.
  - [ ] `compiler-checks-rows` Add the processes, exports, deleted names and deleted cases rows
    - `authorcheckstest` covers each row with a fixture that passes, one that fails and one whose problem is on the base.
    - The PR body gives each row's seconds.
- [ ] `compiler-checks-end-review` Prove the checks and stop requiring review (**PHASE**)
  - [ ] `compiler-checks-old-bugs` Put the old bugs back
    - `docs/evidence/compiler-checks/README.md` lists each bug the design names, the branch that puts it back, the check that failed, its seed and its seconds.
    - Every listed bug fails its check in at least nine of ten runs with different seeds.
  - [ ] `compiler-checks-review-paths` Require review only where the design keeps it
    - A workflow passes `review` on a PR that changes none of the reviewed paths and whose `Doors` row flagged nothing, and reads the list from the base commit.
    - A test covers a compiler-only change, each kind of reviewed path, and a PR that edits the list.
    - `AGENTS.md` and `.github/review.md` say which PRs need a review.
