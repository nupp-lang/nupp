---
category: Testing
---

# Run the documentation's Lua examples

## Design

A Lua example in the docs often says what it prints, and nothing runs it.
`tests/tools/docs/examplestest.nupp` checks each `nupp` example and parses
each `lua` one, but runs neither, so a claim about output is only as true
as the last person who ran it by hand. On
[#860](https://github.com/nupp-lang/nupp/pull/860) a reviewer ran the
examples in `docs/learn/language/lua-differences.md` and found two that
the core contradicts: a weak table example says `false here` where the
core prints `true`, and `io.popen` is said to give a userdata whose
`tostring` is `file (process PID)` where the core gives a table.

A new [author check](../../done/testing/author-checks.md#design), `Doc
examples`, runs each Lua example on the core and compares what it prints
with what the page claims it prints. It is a check like the others: a
hard time bound on each change, a row in the one table, and a failure
only for the change's own problems. Like the differential, the nightly
run has no cap and runs every case.

### The examples

An example is a fenced `lua` block, opened with backticks or tildes, in
a Markdown page under `docs/` or the top-level `README.md`. A caption
(`lua [nupp.lua]`) does not change it. A module docblock's `lua` blocks
show the Lua a call is lowered to, which runs only beside what it was
lowered from, so they stay out.

Three markers on the fence keep a block from running, each for a reason
the page can see:

- `:fragment`, as today: the block is not a whole chunk, so it neither
  parses nor runs alone.
- `:refused`, as today: the block shows what the checker refuses.
- `:norun`, new: the block is a whole chunk that needs what the page
  around it describes, such as a project, the test runner or a value it
  does not define. `examplestest` still parses it.

Every other block runs. A block is never skipped without a marker.

### Claims

A claim is a comment that starts with `-->`, the form the Lua manuals
use. It says what the program writes next, one claim to one line of
standard output:

```lua
print(1 + 1)                  --> 2
print(type(io.popen))         --> function
print(pcall(error, "no"))     --> false no
```

- A claim ends a line of code, or stands on a line of its own, which
  claims the next output line. A print that writes two lines has two
  claims, the second on its own line.
- The program's output lines and the block's claims are compared in
  order, one for one, and an output line no claim names fails. A block
  with no claims must print nothing.
- Spaces and tabs compare as one space, and the ends are trimmed, so
  `print(a, b)` is claimed as `--> a b`.
- `...` in a claim matches any text on that line, for what changes from
  run to run, such as an address: `--> table: 0x...`.
- A note may follow the claim after ` -- `: `--> 1 -- Lua prints 7`.
- A block that shows an error catches it with `pcall` and claims what
  `pcall` returned. A block that raises fails, as any nonzero exit does.

A trailing comment on a line that calls `print` and is not a claim is a
`warn`: it reads as a claim the check cannot see.

### Running

Each block is written to a file of its own under `build/doc-examples/`
and run there with the checkout's `bin/nupp run FILE`, four at a time,
so an example that writes a file writes it under `build/`. Each run has
a bound of 15 seconds. A block its own bound stops has hung, and is
judged as a failing block. On a PR, a merge group and the hook the row
has a bound of 60 seconds, as the other compiler rows do, and a block
the row's bound kept from running is listed as not reached.

The check needs the change's compiler, so it is one of the rows that
`--compiler` adds. The pre-push hook already passes it. In CI it runs in
the `Documentation and site` job, which `classify` selects for every
change to `docs/` or a Markdown file and which builds the compiler
first. That job checks out two commits, as `Fast checks` does, so the
check finds the change's base as `HEAD^1`.

### What a run covers

A PR, a merge group and the hook run the blocks of each page the change
adds or changes. A failing block that the change added or changed is a
`fail`. A failing block the change did not touch is a `warn`, since it
was already on the base. `--all-docs` runs every page, with no row
bound, and fails on any failing block, hung blocks included. The nightly
run and a dispatch pass it, so each of them reaches every block.

A change to the core that changes what an untouched example prints is
found by the nightly run, not by its PR.

### Review

`.github/review.md` names the row. A passing `Doc examples` row is
evidence: review does not run the examples again. When the row failed,
did not run, or is missing for the commit, review runs the examples of
the pages the PR changes by hand, as before.

### Doors this spec opens

None. The `:norun` marker, the `-->` claims, the row and `--all-docs`
are read only by this repository's own checks, tests and review rules.
The docs renderer drops fence options it does not know, so a `:norun`
fence renders as Lua.

### Landing

The spec is in no stage, as author-checks is: it changes only the checks
that run before review, and no gate waits on it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_doc_examples["doc-examples Run the documentation's Lua examples before review"]
    doc_examples_check["doc-examples-check Run each Lua example and compare its output with its claims"]
    doc_examples_markers["doc-examples-markers Mark and convert the existing examples"]
    doc_examples_review_rules["doc-examples-review-rules Tell review what the row owns"]
    doc_examples_measure["doc-examples-measure Measure the check"]
  end
  doc_examples_check --> doc_examples_markers
  doc_examples_markers --> doc_examples_review_rules
  doc_examples_review_rules --> doc_examples_measure
```
<!-- /task-graph -->

## Tasks

- [x] `doc-examples` Run the documentation's Lua examples before review (**PHASE**)
  - [x] `doc-examples-check` Run each Lua example and compare its output with its claims
    - `scripts/authorchecks/docexamples.lua` finds the `lua` blocks of the pages a change adds or changes, skips `:fragment`, `:refused` and `:norun` blocks, runs the rest with `./bin/nupp run`, and compares their output with their `-->` claims, as the design says.
    - A failing block the change added or changed is a `fail`, an untouched one a `warn`, and `--all-docs` runs every page and fails on any failing block.
    - Each run is bound at 15 s, and a block that bound stops is judged as a failing block. On a PR, a merge group and the hook the row is bound at 60 s, and blocks that bound kept from running are listed as not reached. `--all-docs` has no row bound.
    - Blocks run in `build/doc-examples/`, not at the top of the checkout.
    - The `Documentation and site` job checks out two commits and runs it on a PR and a merge group, and with `--all-docs` on the nightly run and a dispatch; the pre-push hook runs it through `--compiler`.
    - `tests/tools/repository/authorcheckstest.lua` covers, in process with a stand-in for the run, a right claim, a wrong claim, an output line no claim names, `...`, a note after a claim, each marker, an untouched failing block, a hung changed block, a block the row's bound did not reach, and `--all-docs`.
  - [x] `doc-examples-markers` Mark and convert the existing examples
    - Every `lua` block under `docs/` and in `README.md` that cannot run alone has `:norun` or `:fragment`, and `scripts/author-checks --all-docs --only "Doc examples"` passes on the PR's head.
    - The output claims in `docs/learn/language/lua-differences.md` are `-->` claims that match the core.
    - `docs/learn/tooling/documentation.md` describes `:norun` and the `-->` claims beside `:fragment` and `:refused`.
  - [x] `doc-examples-review-rules` Tell review what the row owns
    - `.github/review.md` lists `Doc examples` among the compiler rows, says a passing row means review does not run the examples again, and says review runs them by hand when the row failed, did not run or is missing.
  - [x] `doc-examples-measure` Measure the check
    - The PR body gives the row's measured seconds in the hook on this repository's Mac, with `--all-docs` there, and in the PR's own `Documentation and site` job.
