---
category: Testing
---

# Author checks before review

## Design

About half of what review finds in Nupp PRs a check could have found
first: a spec the `graph` script refuses, a broken link, a ticked task
reworded, a file past the size the [epic pass](../../../AGENTS.md#landing-an-epic)
asks for, a differential case a skip list hid, a public change with no
door named, a new test that passes on the base. Each such finding costs a
review round, and the fix of one often brings the next. These checks
move that work to the author, before review, so review can spend itself
on spec intent, design and wrong results no check covers.

They must make PRs land faster, never slower:

- Every check has a hard time bound. A check past its bound stops, and
  its row says what it did not reach instead of waiting.
- They run in the pre-push hook, or in CI beside the build, never as a
  serial step after it. A check that needs no compiler starts with the
  run. One that needs the compiler starts once `build-linux` has, beside
  the integration legs, which take longer.
- Only the change's own problems fail. A problem that is already on the
  base is listed as a note.
- Each check reports `pass`, `fail`, `warn` or `not run`, its measured
  seconds and what it skipped, in one table.

### The runner

`scripts/author-checks [BASE]` runs the checks that need no compiler
over the change from the merge base with `BASE` (default
`origin/core-dev`) to the working tree, and prints the table. It is Nupp
that the pinned seed runs (`scripts/seed-run`), so it runs in CI before any
compiler is built and answers the same whatever compiler a checkout has.
`--body FILE`
gives it the PR body, which only CI has; without one the body rows are
`not run`. The pre-push hook runs it on what the push carries. CI runs it
in an `Author checks` job beside the builds, writes the table to the
job summary, and `required-ci` counts the job.

The checks that need the change's compiler run in CI once `build-linux`
has built it: `nupp duplicates` in the `Fast checks` job, and the
differential in a job of its own. Test strength needs only the base
commit's compiler, so its job starts beside the builds. Each runs under
its own bound and adds its rows to its job summary.

### Existing checks

`nupp duplicates` and the thousand-line rule of the epic pass exist
today but run only when an epic lands. Run on each PR, they lose nothing
and cost seconds:

- File size counts the hand-written non-test source a change adds or
  grows: `.nupp`, `.lua`, `.c` and `.h` files outside `tests/`, `evals/`,
  `bench/` and fixture or corpus folders. One that ends past 1,000 lines
  is a `warn`. One the change takes past 2,000 lines, or adds past 2,000,
  is a `fail`. A file already past 2,000 on the base that grows is a
  `warn`, since splitting it is its own work.
- `nupp duplicates` runs over the `.nupp` files the change adds or
  changes under its work budget. Each group with an occurrence on a line
  the change added is a `warn`. The epic pass keeps the judgement of
  which repetition to share.

### Spec and doc lint

On the files the change touches:

- `graph` refuses no changed spec under `specs/todo/`. `graph` is the
  Avoozl script at the commit [AGENTS.md](../../../AGENTS.md#work-loop-sessions)
  pins. The runner fetches that commit once into `build/avoozl/`, in the
  hook and in CI alike, and its row is `not run` when the fetch fails.
- A spec PR's body has the task graph section `body --spec` draws from
  its specs, and a phase PR's body has the checklist `graph --checklist`
  draws for its phase.
- A relative link on a line the change adds names a file that exists,
  and its `#anchor` names a heading there. A link the change breaks
  elsewhere, by deleting, moving or renaming its target or heading, is a
  `fail` too.
- A backticked repository path on a line the change adds outside
  `specs/todo/` and `specs/design/`, where specs name files their tasks
  will add, names a file that exists. A backticked path anywhere that
  names a file the change deletes is a `fail`.
- A name the change removes from a module's exports is not still named,
  backticked, in `docs/`, `specs/design/`, `README.md` or `AGENTS.md`.
- A line the change adds under `specs/` holds no history note:
  "Superseded", "Amended" or "no longer".
- A task ticked on the base keeps its box, title and acceptance lines.
  It may move, and a spec may move to `specs/done/`. It may drop a
  `Depends on spec:` line once no spec has that name. A phase PR, whose
  body has a `spec-phase` marker, changes its spec only by ticks and the
  task graph block.

### The differential

Two tests hold three oracles today, and the differential runs each case
they hold, with no skip list:

- each `pechunktest` chunk, run through `functiongraph` and again routed
  through the evaluator;
- each `pechunktest` module instance, as `nupp run` runs it, through
  `functiongraph`, and as the routed build runs it;
- each of the 60 programs `pegraphstagetest` generates from its seed,
  under each option set of its first case, compiled by the graph stage
  and run on the interpreter. This runs on arm64 alone, the one host
  that runs the graph stage today.

`pechunktest`'s chunk and module lists, and `pegraphstagetest`'s seed,
program count and option sets, move into a file both tests and the
differential read, so a case is never in one and not the other. Both
tests keep running every case when CI selects them.
`pedifferentialtest` stays out: it already runs its 300 seeded programs
through every evaluator route, with no skip, each time CI selects it.

Each kind of case names the source folders it exercises. Chunks and
module instances exercise `src/nupp/compiler/pe/` and
`src/nupp/compiler/vm/`. Graph-stage programs exercise
`src/nupp/compiler/pe/` and `src/nupp/compiler/s0/`. A change touching
one of those folders touches that kind's area.

The random programs check (`tests/compiler/checks/randomprograms.nupp`)
has since replaced this differential, its job and its file of skips.

A skip names a case and a written reason, in one file. A skipped case
still runs: its failure is listed, and a skipped case that passes fails the run,
since its skip has outlived its reason. A skip with no reason fails. The
job summary lists every skip.

A PR or merge group run spends at most 60 s on cases. It runs first the
cases whose area the change touches, then the others in an order seeded
by the head commit, so each push starts elsewhere, and lists every case
it did not reach. The nightly run and a dispatch run every case, with no
cap.

On [#781](https://github.com/nupp-lang/nupp/pull/781), `pechunktest`
found five routed module instances that answered differently from `nupp
run`, and a skip list kept the test passing. Here such a skip fails as
soon as the case passes, and a skipped case's failure is in the summary
for the reviewer.

### Doors

A change that touches a public surface Nupp ships names it. The check
finds these, each with the name it goes by:

- an opcode id in `src/nupp/compiler/vm/corebytecode.nupp` or a call id
  in `src/nupp/compiler/vm/corelibrary.nupp`, added, changed or
  removed, by its opcode or call name;
- an environment variable the code reads (`getenv`) outside `tests/`,
  added or removed, by its name;
- a name added to or removed from the exports of a standard library
  module, under `src/` but not `src/nupp/`, as `module.name`;
- a published schema: a line inside a table named `*_SCHEMA` of a CLI
  command under `src/nupp/tools/cli/`, by the command's file name;
- a file removed from `bin/`, or from `scripts/` when `docs/` or
  `README.md` names it, by its path. A script only this repository's
  hook, CI and agents run is internal.

A flagged change passes when the PR body has the exact heading
`## One-way doors`, or when a `Door:` bullet of a spec at the head,
which the spec PR approved or this PR adds, holds its name. A phase PR,
whose body has no doors section, passes on its spec's bullet.

It only flags that something public changed. Whether the change is a
one-way door stays with the author and the review. On
[#796](https://github.com/nupp-lang/nupp/pull/796) the data stack opcode
ids 244 to 246 shipped with no door named. The hook has no PR body, so
there a change no `Door:` bullet names is a `warn`. CI holds it to the
body too, and a merge group run, which has no body, checks only the
bullets.

### Test strength

A new test case must fail on the base, or it tests nothing the change
did. A CI job beside the builds builds the base commit's compiler from
the content-validated cache, puts the change's test files over the
base's, and runs each new case alone with `--case=SUITE/CASE`. A case
that passes there is a `fail`, unless the line above its function says
`-- base-passes: REASON`. A change that touches only test files has
nothing for its tests to fail on, and its row says so. The job's bound
is 15 minutes; the cases it did not reach are listed.

Diff coverage waits on coverage of Nupp's own sources. `nupp test
--coverage` instruments a project's build, and on this repository's
suites it records no file: `nupp test --coverage lexertest` reports
"coverage data is incomplete" and an empty `lcov.info`. Until it does,
the row for diff coverage is `not run` and says why. The case strength
check still catches a new test that passes on the base, as on
[#796](https://github.com/nupp-lang/nupp/pull/796), whose new placement
tests passed there.

### Review

Lens-review reads `.github/review.md` at the base as the repository's
own review rules, and applies its own brief where the two conflict. The
file says where to read each check's row and how to use it: a passing
row is evidence the review cites instead of redoing its work, and an
area whose check failed, is missing or did not run is reviewed as
before. Capped and skipped differential cases stay review's to weigh.
The file can add rules, not drop one the brief requires, so it gives
the brief's own checks, such as `graph` on a spec PR, no exemption.

### Doors this spec opens

None. The runner, its flags, the `base-passes:` marker, the skip file
and the differential's settings are read only by this repository's own
hook, CI and tests. `required-ci` stays the one required check, so no
ruleset changes.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_author_checks_text["author-checks-text Run the existing checks and a spec and doc lint before review"]
    author_checks_runner["author-checks-runner Add scripts/author-checks, which runs each check under a time bound and prints one table"]
    author_checks_existing["author-checks-existing Run nupp duplicates and a file-size limit on what a change adds or grows"]
    author_checks_spec_lint["author-checks-spec-lint Lint specs and docs before review"]
    author_checks_text_measure["author-checks-text-measure Measure the text checks"]
  end
  subgraph phase_author_checks_behavior["author-checks-behavior Check wrong results, doors and test strength before review"]
    author_checks_differential["author-checks-differential Run the chunk, module and graph-stage differential with no skip list"]
    author_checks_doors["author-checks-doors Flag a public change with no door named"]
    author_checks_test_strength["author-checks-test-strength Make each new test fail on the base"]
    author_checks_review_rules["author-checks-review-rules Tell review what the checks own"]
    author_checks_behavior_measure["author-checks-behavior-measure Measure the checks this phase adds"]
  end
  author_checks_runner --> author_checks_existing
  author_checks_existing --> author_checks_spec_lint
  author_checks_spec_lint --> author_checks_text_measure
  author_checks_text_measure --> author_checks_differential
  author_checks_differential --> author_checks_doors
  author_checks_doors --> author_checks_test_strength
  author_checks_test_strength --> author_checks_review_rules
  author_checks_review_rules --> author_checks_behavior_measure
```
<!-- /task-graph -->

## Tasks

- [x] `author-checks-text` Run the existing checks and a spec and doc lint before review (**PHASE**)
  - [x] `author-checks-runner` Add `scripts/author-checks`, which runs each check under a time bound and prints one table
    - `scripts/author-checks` runs under LuaJIT and under `./bin/nupp run`, and prints one row per check with its result, its measured seconds and what it skipped.
    - A check past its bound stops, its row is `not run` and names what it did not reach, and the runner exits 1 only on a `fail`.
    - The pre-push hook runs it over what a push carries, and an `Author checks` job in `compiler.yml` runs it beside the builds, writes the table to its job summary, and is one of the jobs `required-ci` requires.
    - `cichangeclassifiertest` and `.github/ci-coverage.json` cover the new job.
    - `tests/tools/repository/authorcheckstest.lua` runs the runner's checks in process on fixture trees.
  - [x] `author-checks-existing` Run `nupp duplicates` and a file-size limit on what a change adds or grows
    - A non-test source file the change adds or grows past 1,000 lines is a `warn`, and one it takes or adds past 2,000 lines is a `fail`, as the design says.
    - `nupp duplicates` runs on the changed `.nupp` files under its work budget in the hook and in the `Fast checks` job, and each group with an occurrence on an added line is a `warn` row entry.
    - A test covers a file grown past each bar, a file already past 2,000 on the base, and an excluded test file.
  - [x] `author-checks-spec-lint` Lint specs and docs before review
    - The runner runs `graph` on each changed spec under `specs/todo/`, and on a PR checks the body's task graph section or phase checklist, as the design says.
    - It checks relative links and anchors, backticked paths, removed export names in docs, history notes in specs and ticked tasks, and fails only on the change's own problems.
    - A test covers each check with a fixture that passes, one that fails and one whose problem is already on the base.
  - [x] `author-checks-text-measure` Measure the text checks
    - The PR body gives each row's measured seconds in the hook on this repository's Mac and in the PR's own `Author checks` job.
- [x] `author-checks-behavior` Check wrong results, doors and test strength before review (**PHASE**)
  - [x] `author-checks-differential` Run the chunk, module and graph-stage differential with no skip list
    - `pechunktest`'s chunk and module lists and `pegraphstagetest`'s seed, program count and option sets live in one file that both tests and the differential read.
    - A case's area is the source folders its kind names in the design, and a change touching one runs that kind first.
    - A skip in `tests/compiler/pe/differentialskips.lua` needs a reason, every skip is listed in the summary, and a skipped case that passes fails the run.
    - A PR or merge group run spends at most 60 s on cases, runs touched areas first and then an order seeded by the head commit, and lists every case it did not reach; the nightly run and a dispatch run every case.
    - It runs in its own job after `build-linux`, beside the integration legs, and `required-ci` requires it.
    - A test covers the order, the cap, the listing of cases not run and each skip rule, in process.
  - [x] `author-checks-doors` Flag a public change with no door named
    - The runner flags each public change the design lists, by its name, and fails it on a PR when the body has no `## One-way doors` heading and no `Door:` bullet of a spec at the head holds its name.
    - A test covers each kind of change, a body with the heading, a phase PR whose spec's bullet names the change, and a merge group run.
  - [x] `author-checks-test-strength` Make each new test fail on the base
    - A CI job beside the builds runs each new case on the base commit with the change's test files, and a case that passes there fails the row unless marked `-- base-passes: REASON`.
    - The job stops at 15 minutes and lists what it did not reach, and its summary has a diff coverage row that is `not run` and says why.
    - A test covers how new cases are found, the marker, and a change to test files only.
  - [x] `author-checks-review-rules` Tell review what the checks own
    - `.github/review.md` names where each check's row is read, says a passing row is evidence the review cites instead of redoing its work, and says an area whose check failed, is missing or did not run is reviewed as before.
  - [x] `author-checks-behavior-measure` Measure the checks this phase adds
    - The PR body gives the measured time of the differential, door and test strength rows in the PR's own CI run.
