# Review rules

These add to the lens-review brief. Where one conflicts with it, the brief
wins.

## Phase PRs

Review the phases named in the PR together. Check their acceptance
criteria against the spec on the base, including how the changes work
together. For work that remains open, check the reason against the
[work-loop instructions](../AGENTS.md#work-loop-sessions) and verify
that the landed code works on its own. Report concrete findings with
evidence. A clean review can say `No findings.`

## Author checks

The author checks run before review, so a review spends itself on what no
check can find. Read their rows for the commit under review:

- `scripts/author-checks origin/BASE`, run in the clone at that commit,
  prints the rows that need no compiler in seconds: File size, Spec graph,
  PR body, Links, Paths, Removed exports in docs, History notes, Ticked
  tasks, Unused exports, Deleted names, Deleted cases, Doors, Test strength
  and Diff coverage. Pass `--body FILE` with the PR body for the body
  rows.
- Once CI has run on the commit, the job logs and summaries of its
  `Compiler matrix` run hold the rest: `Author checks` (the same rows, with
  the PR body), `Fast checks` (Duplicates), `Documentation and site` (Doc
  examples), `Differential`, each `Compiler check` leg and `Test
  strength`. Read a log with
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
- **Differential.** It runs the cases it lists and no others. Cases under
  "Not reached", "Skipped and failing" and each skip's reason are the
  review's to weigh, and so is a wrong result no case covers.
- **Compiler checks.** A leg passes only when its check completed its
  floor of cases within 60 s. The cases it lists as not reached are the
  review's to weigh, and so is what its file's paths do not select.

What stays with review whatever the rows say: spec intent and missing
tasks, two texts that contradict, prose claims about code, trust and
permission holes, design calls, and wrong results no check covered.
