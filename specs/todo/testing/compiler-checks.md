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
- The nightly run has no extended form of a check. One that needs it to
  be useful does not fit this spec.
- The checks run beside each other after `build-linux`, each in a leg of
  its own that `required-ci` waits on, and only when a change touches the
  compiler, the runtime or the tests they read.
- Each check is one file under `tests/compiler/checks/`, which holds its
  command, its floor and the paths that select it. The suite it runs and
  the runner are in that folder too. CI makes a leg of each check file,
  so adding a check edits no shared list.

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
Both of the latter hold each program to its recorded answer. The random
programs below replace the job.

### What has to be true first

- The nightly run's macOS core guest legs fail because
  `tests/core/guests/inventory.json` lacks cases that pass, such as
  `guest:peCasts:normal`, because `unit:harness` fails, and because cases
  it does list, such as `guest:loaddataprobe`, went missing. Those legs
  are the only place CI runs the whole guest catalog, `loadhostile`
  included.
- `pedifferentialtest` starts at seed 1 in every run, so CI has only ever
  run the same 300 programs.
- The Nupp corpus needs independent expected results even when the optional
  shared-subset comparison cannot run.

### Random programs

`tests/compiler/pe/generator.lua` makes integers, floats, Booleans, loops
and calls. The evaluator bugs reviews found were elsewhere. The generator
gains:

- records that own, with a `close` that logs its id, in `do` blocks,
  loops, early returns, `break`, moves and the second or later result of
  a call;
- `uint64` values and literals above the largest int64;
- native units whose variables and fields are 8 to 64 bits wide, signed
  and unsigned, and are written from more than one width, or as a Boolean
  and then an integer through `and` and `or`.

Generate expected cleanup logs from the owners in scope and their moves.
Each exit closes the remaining owners once, in reverse order. Check unsigned
order, division and text against independent integer fixtures. Compare
native units with interpretation.

Use the existing Lua twin only as an independent check where both languages
deliberately agree. Keep a mismatch in that subset a failure. Give divergent
cases a Nupp fixture and an explicit expected result. Never change Nupp to
satisfy an incidental Lua result. See the
[Nupp language contract](../language/nupp-language-contract.md#requirements).

A clean refusal is counted and is not a failure when the construct is
listed as refused. A fault raised inside the compiler always fails.

On a pull request the first seed comes from the head commit, so each push
runs new programs, and the report prints it. A merge group runs the
committed corpus and then today's seeds, 1 to 300, on the merged tree.
Those are the same in every run and pass on `core-dev`, so the queue
fails only on what the merge breaks. The nightly run takes its seed from
the commit it runs on. A failure is shrunk and printed as a corpus file.
An old bug a new seed finds is fixed or is skipped with a written reason,
as `differentialskips.lua` does today.

This would have caught the second result never released in
[#720](https://github.com/nupp-lang/nupp/pull/720), the late release in
[#728](https://github.com/nupp-lang/nupp/pull/728), the unsigned results
in [#781](https://github.com/nupp-lang/nupp/pull/781) and the faults in
[#806](https://github.com/nupp-lang/nupp/pull/806) and
[#814](https://github.com/nupp-lang/nupp/pull/814).

### Each pass, before and after

The check makes small random native graphs and runs each with
`graphrun.lua`. For the graph stage it applies one pass and runs the
graph again. The owned backend's rewrites happen inside lowering and
leave machine IR, so for those it lowers the graph and runs the result
with `src/nupp/compiler/s0/oracle.nupp`. The answer and the memory must
match. The graphs include blocks that branch to themselves, a store after
the load a pass carries, and words with bits set above a mask. Both
miscompiles of #781 that were found only by reading have those shapes.
Seeds work as they do for programs, with a fixed range of their own in
the queue.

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
each operand whose bound admission can check, the value one past it must
fail internal binary admission before execution. A chunk with the value
just inside must load. It then runs in a child process, where it may
finish, raise, or end as an invalid program, and nothing else: memory
on both sides of the stacks and arrays it was given holds a pattern that
must be unchanged. An admitted opcode with no chunk fails by name, so a
new opcode cannot land without one. The forged heap header of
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

These join `scripts/author-checks` and need no compiler. Each has a bound
of 60 s in its runner, as every check here does:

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
miscompiles of #781. When the branch check landed, the untested branches
of #831 and #852 go back too. A check that misses its bug is not done.

After that a workflow posts `review` as passed, with "No review needed",
on a PR whose every changed path, both names of a rename included, is on
a list of paths that need none: the compiler, the runtime, build tooling
and their tests, and a spec whose only change is the ticks the `Ticked
tasks` row allows a phase PR. A path on no list needs a review. These need one even
where they sit under a listed folder:

- what decides a PR may land: `.github/`, `.githooks/`,
  `scripts/author-checks`, `scripts/author-checks.lua`,
  `scripts/authorchecks/`, `scripts/toolchain.pins`,
  `tests/compiler/checks/`, the generators, `graphrun.lua`,
  `src/nupp/compiler/s0/oracle.nupp`, the skip lists, and a corpus file
  changed or deleted. A corpus file added needs none. Six of the last 21
  findings were faults in new checks;
- what the loader admits from a chunk a program made: `chunkadmission`,
  `guestloader`, `chunkopcodesgen` and the handlers of an opcode that
  indexes memory;
- surfaces the `Doors` row cannot see: command line flags, `nupp.lua`
  keys, and the image, snapshot and bundle formats.

A PR also needs a review when the door finder finds any public change,
named or not, or when its body has `## One-way doors`. The `Doors` row
itself passes a door that is named, so its result is not enough.

The workflow decides whether code lands without a reader, so a PR must
not be able to change its answer:

- It runs from the base branch's copy, on `pull_request_target`, with
  `statuses: write` and read access to contents and pull requests, and no
  secrets. It may fetch the head's objects to read them, but never checks
  out the head or runs anything from it.
- A file list shorter than the PR's count of changed files, or any error,
  needs a review. One run at a time decides for a PR, and the newest
  decides last.
- It acts only on a PR into `core-dev`, from a branch of this repository.
  A fork's PR needs a review.
- It decides again when the head, the base or the body changes. When the
  answer changes to needing a review, it posts `review` as pending over
  its own earlier pass.
- It never replaces a `review` a reviewer posted on that commit.
- A status belongs to a commit, so a head that another open PR shares
  needs a review.

The ruleset keeps its `review` context and does not change.

What these checks do not catch reliably: the missing collector root and
the Windows stack memory of
[#775](https://github.com/nupp-lang/nupp/pull/775), the library pin of
#781, a false claim in prose or a benchmark write-up, and a task that was
the wrong one to build. When the branch check does not fit in 60 s, they
also miss most behavior no test holds, and review ends all the same.

### Doors this spec opens

None. The checks, their markers, seeds, floors and the list of reviewed
paths are read only by this repository's own hook, CI and tests.

### Landing

The spec has no stage, as author-checks has none, and no spec waits on
it. The [landing order](../planning/rewrite-nupp.md#design) lists it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_compiler_checks_ready["compiler-checks-ready Make the checks that exist run, vary and fit"]
    compiler_checks_nightly["compiler-checks-nightly Make the nightly core guest legs pass"]
    compiler_checks_seeds["compiler-checks-seeds Run new programs against independent results"]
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
  - [x] `compiler-checks-nightly` Make the nightly core guest legs pass
    - `tests/core/guests/inventory.json` lists every guest case the harness runs, no listed case is missing from a run, and `unit:harness` and `guest:harness` pass.
    - The eight `macOS arm64 / core guests` legs pass on a dispatched run, linked from the PR body.
  - [ ] `compiler-checks-seeds` Run new programs against independent results
    - On a pull request `pedifferentialtest` takes its first seed from the head commit and prints it. A merge group runs the committed corpus and seeds 1 to 300. The nightly run takes its seed from its commit.
    - Require the Nupp corpus and independent expected results on Linux arm64. Report shared-subset comparisons separately when the reference interpreter is available. Test a deliberate mismatch and verify that missing Lua skips no Nupp case.
  - [ ] `compiler-checks-limit` Hold a check to 60 s of wall time
    - One runner starts each check, stops it at 60 s from the start of its command, prints what it did not reach, and fails it under its floor of cases.
    - CI makes one leg after `build-linux` of each file under `tests/compiler/checks/`, and `required-ci` requires every leg the change selects. `cichangeclassifiertest` and `.github/ci-coverage.json` cover the job, and a test adds a check by adding a file alone.
    - The random programs run in the first leg, the `Differential` job is removed, and every chunk, module instance and graph-stage program it ran still runs in `pechunktest` or `pegraphstagetest`. `pedifferentialtest` leaves the ordinary lanes on Linux arm64, and `.github/review.md` names the new legs in place of the job.
    - A test covers the stop, the list and the floor in process, with a stand-in clock.
    - The PR body gives the leg's time in three CI runs, each at most 60 s.
- [ ] `compiler-checks-generated` Compare generated programs, graphs, edits and chunks (**PHASE**)
  - [ ] `compiler-checks-kinds` Generate the cases reviews found bugs in (**PARALLEL**)
    - [ ] `compiler-checks-programs` Generate owners, unsigned words and native widths
      - `generator.lua` makes each construct the design lists. Compare the order and count of closes with the expected log, including moves and early exits. Cover unsigned limits with independent fixtures.
      - A fault inside the compiler fails, and a refusal fails unless its construct is listed as refused.
      - The PR body gives the check's time in three CI runs, each at most 60 s, and the number of programs each ran.
      - It is a file under `tests/compiler/checks/`, and its leg is required.
    - [ ] `compiler-checks-passes` Run random graphs before and after each pass
      - Every pass `graphpasses` runs is applied alone, and the owned backend's lowering is compared through its oracle, on graphs of the shapes the design lists.
      - The PR body gives the check's time in three CI runs, each at most 60 s, and the number of graphs each ran.
      - It is a file under `tests/compiler/checks/`, and its leg is required.
    - [ ] `compiler-checks-warm` Compare a warm check with a fresh one after random edits
      - Each kind of edit the design lists runs at one, two and three modules' distance, in process.
      - The PR body gives the check's time in three CI runs, each at most 60 s, and the number of edits each ran.
      - It is a file under `tests/compiler/checks/`, and its leg is required.
    - [ ] `compiler-checks-hostile` Load altered chunks that hold every admitted opcode
      - The suite reads the admitted opcodes from the generated opcode table and fails by name on one no chunk holds.
      - One past each bound admission checks is refused as a bad binary format, and a chunk at the bound loads and ends in one of the ways the design lists with the guard patterns unchanged, on Linux.
      - The PR body gives the check's time in three CI runs, each at most 60 s.
      - It is a file under `tests/compiler/checks/`, and its leg is required.
- [ ] `compiler-checks-change` Check what a change adds and deletes (**PHASE**)
  - [ ] `compiler-checks-reach` Fail a changed branch no test takes
    - The PR body gives the time to compile and run `src/nupp/compiler/pe/evaluate.nupp` and `src/nupp/compiler/s0/allocate.nupp` with counters. When either cannot fit in 60 s, the check is not added, and the design records the times.
    - When it fits, `authorcheckstest` covers a side no case took, both markers and a change with no branch, three CI runs take at most 60 s each, and its leg is required.
  - [ ] `compiler-checks-rows` Add the processes, exports, deleted names and deleted cases rows
    - `authorcheckstest` covers each row with a fixture that passes, one that fails and one whose problem is on the base.
    - The PR body gives each row's time in three CI runs, each at most 60 s.
- [ ] `compiler-checks-end-review` Prove the checks and stop requiring review (**PHASE**)
  - [ ] `compiler-checks-old-bugs` Put the old bugs back
    - `docs/evidence/compiler-checks/README.md` lists each bug the design names, the patch that puts it back, kept beside the list, the check that failed, its seed and its seconds.
    - Every listed bug fails its check in at least nine of ten runs with different seeds.
  - [ ] `compiler-checks-review-paths` Require review only where the design keeps it
    - The workflow passes `review` only as the design says: from the base's copy, on listed paths alone, with no public change found and no doors heading, and never over a reviewer's status.
    - A test of its decision covers a compiler-only change, each kind of reviewed path, a path on no list, a rename out of a reviewed path, an edit to the workflow itself, an edit to a check's suite, a file list cut short, a named door, a fork, another base branch, a shared head, and an edited body.
    - `AGENTS.md` and `.github/review.md` say which PRs need a review.
