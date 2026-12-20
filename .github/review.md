# Review rules

These add to the lens-review brief. Where one conflicts with it, the brief
wins.

## Phase PRs

A phase PR may leave some of its phase's tasks unticked, as
[AGENTS.md](../AGENTS.md#work-loop-sessions) says. Hold it to the tasks it
ticks, and check that the base works without the rest. An unticked task is
no finding unless a ticked one needs it.

## Author checks

The author checks run before review, so a review spends itself on what no
check can find. Read their rows for the commit under review:

- `scripts/author-checks origin/BASE`, run in the clone at that commit,
  prints the rows that need no compiler in seconds: File size, Spec graph,
  PR body, Links, Paths, Removed exports in docs, History notes, Ticked
  tasks, Doors, Test strength and Diff coverage. Pass `--body FILE` with
  the PR body for the body rows.
- Once CI has run on the commit, the job logs and summaries of its
  `Compiler matrix` run hold the rest: `Author checks` (the same rows, with
  the PR body), `Fast checks` (Duplicates), `Documentation and site` (Doc
  examples), `Compiler checks` and `Test strength`. Read a log with
  `gh run view RUN --repo nupp-lang/nupp --job JOB --log`.

Use each row this way:

- **`pass`.** The row is evidence. Cite it, and don't redo its work.
- **`fail`, `not run`, or no row for the commit.** Review the area as if
  no check existed.
- **`warn`.** Judge each item it lists. Duplicates lists repetition the
  change adds; which of it to share is the review's call.
- **Doors.** The row only flags that something public changed. Whether a
  flagged change is a one-way door, and whether its door is named, is
  still the review's.
- **Doc examples.** A `pass` means each Lua example of the pages the PR
  changes ran on the core and printed what its `-->` claims say, so don't
  run those examples again. When the row failed, did not run or is
  missing, run them by hand. A `nupp` example's stated output, and a
  `:norun` block, are still the review's.
- **Compiler checks.** Each selected check reports the number of comparisons
  it made, its wall time and the cases it did not reach. The ordinary
  integration suites cover recorded chunk, module and graph-stage answers.

What stays with review whatever the rows say: spec intent and missing
tasks, two texts that contradict, prose claims about code, trust and
permission holes, design calls, and wrong results no check covered.
