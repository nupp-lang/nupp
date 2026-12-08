# Agent guidance

Nupp provides language-aware CLI tools for working on `.nupp` source. Run
commands from the repository root with `./bin/nupp`.

Repository skills live in `.agents/skills/<name>/SKILL.md`. Keep them there
rather than in client-specific skill directories.
For C changes, use the [Nupp C style skill](.agents/skills/nupp-c-style/SKILL.md)
and its pinned formatter.

## Making changes

Do changes in a worktree. When finished, merge the trunk, `core-dev`, into
your branch, resolve conflicts, push your branch and land it through the
merge queue (see "Verification" below). Never rebase or force push a pushed
branch: the queue squashes each PR into one commit.
When complete, delete the worktree unless the session removes it (see
"Worktree setup"). Leave no attribution in commits,
do not use conventional commits, use imperative language, and keep commit
lines under 72 characters.

Before every commit, run `./bin/nupp fmt --write` on all changed code files.

When validation costs more than the changes, batch up to three or four related
changes behind one validation or stage-zero boundary. Keep a separate, buildable,
formatted commit for each change. Run the union of their affected checks once on
the finished batch before pushing; that run validates its tip, not every earlier
commit. Bisect a failing batch by commit. Ordinary changes still land individually.

The trunk moving underneath you while you integrate, and the merge that follows,
is the expected, natural consequence of other agents working in parallel out
of their own worktrees. Do not report this or call it out as needing
attention: it is not an incident. Only report when integrating surfaces an
actual incident — one that changes the design or implementation in a way
the original work did not anticipate. Adjusting code to resolve a merge
conflict does not on its own meet that bar.

### The stage-zero compiler

The compiler is written in Nupp, so the first build of a checkout is done by
another compiler: the root CLI image of the release named by
`STAGE0_IMAGE_TAG` in `scripts/toolchain.pins`, fetched and verified against the
digest beside it by `scripts/toolchain stage0-image` and cached once per
machine. Nothing about it is committed. `bin/nupp` asks for it only when the
checkout has no VM compiler, and lowers these sources with it into one
(`scripts/vm-cli build`).

That imposes two rules. **`src/`, the standard library and the runtime beneath
them may only use language features the pinned image already understands**: a
feature you add today reaches the compiler's own sources a release later, once
an image carrying it is published and the pin moves to it. And **the runtime
must keep loading the pinned image's format** until the pin moves past it, so a
graph image format change keeps the previous decoder. `nupp fixpoint` catches
the first, because its first stage is lowered by that image, and
`rustabitest` the second.

The same rule reaches `nupp.lua`: the pinned image reads that manifest, so a
manifest key it does not know about fails every build before anything is
compiled.

### Worktree setup

Use the repository helper so a new worktree seeds the content-validated
compiler cache and test timings, reuses the repository-wide toolchain cache,
and turns the formatting hook on:

```sh
./scripts/worktree example-task /private/tmp/nupp-example-task origin/core-dev
```

When `sccache` is installed, `bin/nupp`, `scripts/toolchain` and
`scripts/vm-cli` set `RUSTC_WRAPPER=sccache`, so parallel worktrees compile each
Rust dependency once; set it yourself for direct `cargo` commands.

Use task-specific branch and directory names. Never replace an existing
cache path; inspect it instead. Run subsequent Nupp commands from the task
worktree. Removing the completed worktree removes its local seeded caches, not
the repository-wide native cache.

Remove your own worktree once its work has landed on `core-dev`, and not before: a
worktree still holding unmerged work is the work. Leave every other worktree
alone, in whatever state it is in. One that looks abandoned may be a task
somebody else has open, and uncommitted changes in a tree that is not yours are
not yours to decide are finished.

Only remove a worktree that would otherwise outlive the session. One the
session created for you, and removes itself when it closes, is also the
session's working directory, so deleting it early breaks the session and saves
nothing. Leave it once the work has landed.

## Responding to prompts

Answer directly and keep the bottom line up front. Do not label it explicitly
as "BLUF" or bottom line up front. Just say the answer, then give details.

Be brief. A yes-or-no question is answered by the first word. Finished work
needs a sentence, not a report: no file-by-file enumeration, no list of which
suites passed, no "what I did" and "what I verified" sections. The diff and
the test output already say those things, and repeating them buries the part
that is actually worth reading.

Spend the words where they earn their place -- a failure, a surprise, a
decision that went against the obvious choice, or something found along the
way that changes what to do next. Compress the successes and report the
problems in full.

## Language tools

Source positions are 1-based byte line and column numbers. Prefer `--json`
when consuming results programmatically; every command that takes it also
takes `--schema`, which prints the JSON Schema of that output. Colour is off
whenever output is not a terminal, so piped output never carries escapes.

- `./bin/nupp reference language` prints the whole language in about fifteen
  thousand tokens: every construct, a compiled example of each, and the codes that
  report misuse. Read it before writing `.nupp` if you have not already.
  `--format skill` ejects it as an agent skill.
- `./bin/nupp reference` with no chapter lists every section by name, and
  `--section NAME` prints one — a few hundred words rather than the chapter's
  thousands. A section is named by its heading or by any `docs` pointer at it,
  so the anchor a diagnostic carries can be followed directly. Reach for a
  section when the question is about one construct, and the chapter only when
  it is not.
- `./bin/nupp reference --for CODE` prints whichever sections explain a
  diagnostic code, which is what you have when a check reports one.
- `./bin/nupp check [FILE...]` type-checks source. In a `.nupp` file unknown
  variables and untyped exports are errors; `.lua` is plain Lua the typed layer
  is refused in.
- `./bin/nupp check --json [FILE...]` returns structured diagnostics and
  available fixes. Read `help` and `related` before editing, and apply a whole
  titled fix rather than selecting individual edits from it.
- `./bin/nupp build --json [FILE...]` returns the same diagnostics alongside
  what the build wrote, so one call says both what failed and what landed.
- `./bin/nupp explain CODE [--json]` describes a diagnostic code: the rule, a
  program that reports it, and the same program corrected. Every diagnostic
  carries a `docs` anchor pointing at the same reference.
- `./bin/nupp bc FILE` prints the VM bytecode a file compiles to, beside the
  source line each instruction came from. It needs the VM-hosted compiler.
- `./bin/nupp lsp inspect --json FILE LINE COLUMN` describes the symbol at a
  position.
- `./bin/nupp lsp definition --json FILE LINE COLUMN` finds its definition.
- `./bin/nupp lsp references --json FILE LINE COLUMN` finds semantic
  references; add `--include-declaration` when needed.
- `./bin/nupp lsp symbols --json [--file FILE] [PATTERN]` searches workspace or
  document symbols.
- `./bin/nupp lsp rename FILE LINE COLUMN NEW_NAME` previews a semantic rename.
  Add `--write` only when the requested change should be applied.
- `./bin/nupp lsp artifacts --json FILE LINE COLUMN` lists what the file
  compiles to and names the function at the position.
- `./bin/nupp lsp artifact --kind bytecode|image FILE` prints one of them: the
  bytecode listing beside the source lines it came from, or the image itself;
  under `--json` a listing carries its own mapping.
- `./bin/nupp lsp actions --json FILE LINE COLUMN` lists code actions. Use
  `--only quickfix` to narrow the results.

## Finishing work

Generally do not leave behind unfinished work for a task. Rather than reporting
unfinished work that was asked to be completed, complete it. For work that
truly needs a concerted followup, add a GitHub issue to track it.

## Verification

`scripts/test-changed [REF]` validates the union of the CI surfaces reached by
commits since `REF` (default `origin/main`), staged, unstaged, and untracked
files. It uses the CI classifier, runs each selected group once, and runs
fixpoint when selected. `--list-suites` previews the selection; `--fresh`
forces execution instead of passing-result reuse. Markdown and CSS changes
call for direct inspection. Compiler changes still select broadly.


`.githooks/pre-push` refuses a push carrying source `nupp fmt` would rewrite, or
a module path spelled inline that the `inline-module-path` lint would turn into an
import, asking only about the files that push adds or changes. CI holds the whole
tree to the same lint with `nupp check --deny inline-module-path`. `scripts/worktree` points
`core.hooksPath` at it; an existing checkout enables it once with

```sh
git config core.hooksPath .githooks
```

It is the one CI failure that never needs judgement — there is a single
formatted spelling and `nupp fmt --write` produces it — and the one most worth
catching here, because several worktrees land on one trunk through one merge
queue, and a queued run that fails on it holds up the PRs behind it. `git push
--no-verify` skips it; CI still asks.

C is laid out as PUC-Rio Lua's own C is (`.clang-format`): two-space
indentation, braces on the line that opens them, `else` on the line after the
closing brace, and a space between a function's name and its parameters where
it is defined. The body of every `if`, `else`, `for`, `while` and `do` is a
braced block, even a single statement. Within a function, a blank line goes before and after each `if`,
`for`, `while`, `switch` and `do`, and before each `return` that follows other
statements, except where the statement opens or closes its block
(`.uncrustify.cfg`). `scripts/format-c --write` writes both, the hook refuses a
push carrying C it would rewrite, and CI's first job checks the same whenever
C or the formatting setup changed. `scripts/lint-c` holds the same files to a
pinned clang-tidy (`.clang-tidy`, which gives the reason for each check it
leaves out), in that job and in the hook for the C a push changes; suppress a
false positive where it stands, `/* NOLINT(check) */` with the reason.
`scripts/core-bridge --sanitize --test` builds the bridge, guard and
contracts under ASan and UBSan and runs the contracts, which the macOS
core-guest leg does with a few guests. No tool
places the blank lines around a file's preprocessor groups, so write them as
Lua does: a blank line before and after each run of `#define`s, `#include`s or
conditionals, with a comment that documents a macro kept directly above it.
The same script formats the CMake that builds the C (gersemi, `.gersemirc`),
which is written the same way: a comment saying what the file builds and who
runs it, and blank lines, kept by hand, around each `if`, `foreach` and
`function` block and between groups of commands.
Write C as it reads there: one statement per line, named constants rather than
bare numbers, and small functions over dense ones. Name C files and
identifiers as Lua does: lowercase and run together, with no underscores or
hyphens (`definitionlist.c`, `nuppmarkdownrender`, `storele64`), and
UPPERCASE for constants and macros.
Use luacase for Nupp-owned C directories under `native/`.

`./bin/nupp task proofs` runs the CBMC proofs. Pass one or more names from
`native/proofs/proofs.nupp` to select individual proofs. The task finds `cbmc`
on `PATH` or uses the executable named by `CBMC`. See
[the C proofs skill](.agents/skills/nupp-c-proofs/SKILL.md) when adding a proof.

- `./bin/nupp test [SUITE...]` runs the test suite, or only the named suites:
  `./bin/nupp test doctest` finishes in seconds where the whole suite takes
  about nine minutes. `--json` reports a record per test — name, status,
  duration, and the failure's message, file and line.
- `./bin/nupp test --list-groups` names the suite groups, and `--group=NAME`
  runs one. `--lane=shared` is the hundred-odd suites that share a process and
  finish in half a minute; `--exclude-group=NAME` is how a later broad run
  covers what an earlier focused one did not. `--list-suites` prints what a
  selection would run without running it.
- Run the suites that cover what changed, not the whole suite. Changes to the
  documentation generator are covered by `doctest`; match other suites to the
  area in the same way. The full suite is for changes that reach broadly — the
  checker, the compiler pipeline, the runtime — or when a focused run is not
  obviously enough. Running it on a change it cannot reach spends ten minutes
  to learn nothing, and its unrelated pre-existing failures then have to be
  sorted out from the ones the change caused.
- For Markdown and CSS changes, verify the affected content or styling directly.
  Do not run `doctest` unless the documentation generator or its behavior changed.
  If a documentation command starts rebuilding the compiler solely to verify
  Markdown or CSS, stop it and use an existing build or inspect the source and
  assets. Report any verification you could not complete.
- A change that behaves differently from one platform to another is verified
  on those platforms before it is pushed, not by waiting on CI. A CI run takes
  hours where a local run of the affected suites takes minutes. That covers:
  - processes, shells and command quoting;
  - paths and line endings;
  - files and permissions;
  - the native layer, FFI and C dependencies;
  - toolchain and provisioning scripts;
  - the test runner and the CI scripts themselves.

  Use whatever the machine has for the other platforms, whether a container, a
  virtual machine or a remote host. Look for a local skill or README describing
  that machine's setup; how to set one up is machine-specific and stays out of
  this repository. Run the suites that cover the change on each platform it can
  reach. CI does not run macOS for a push: a change is tested on a Mac before
  it is pushed, and the nightly run is the backstop. Add the `ci:macos`
  label to the PR to ask for it anyway. A change that cannot behave
  differently, such as most checker, compiler and library work, does not need
  this. A failure that appears only
  under emulation (x86-64 on ARM, for one) is checked against CI before the
  code is changed for it.
- `./bin/nupp fixpoint` verifies that the compiler image rebuilds itself
  byte-identically, starting from the pinned stage-zero image. CI runs it
  on trunk pushes, nightly and on dispatch, not for pull requests or task
  branches, so run it locally before pushing a change to compiler sources.
  Those runs also skip the compiler's second build with its own lowering.
- What CI runs for a change is decided by `.github/scripts/classify-changes.lua`
  from the paths it touches, and `required-ci` is the single status that
  summarizes the run. A path no rule classifies selects the general jobs.
  A pull request or task-branch run keeps only the Linux checks; macOS,
  Windows and the fixpoint run in the merge queue on the commit it lands.
  The C proofs run only when a covered C source or header changes.
  `tests/tools/repository/cichangeclassifiertest.lua` and
  `.github/ci-coverage.json` hold the classifier, the workflow and the test
  groups to one account of what is covered.
- Land finished work through a pull request into `core-dev`. A ruleset holds
  `core-dev` to a merge queue, so a direct push to it is refused. Push your
  branch by name, open its PR, and queue it at once with
  `gh pr merge N --repo nupp-lang/nupp --auto`. No person reviews it, but a
  review session posts its `review` status (see "Work-loop sessions"). The
  queue runs CI on the PR merged with everything ahead of it and merges it
  when `required-ci` and `review` pass. A red `core-dev` is fixed forward, by whoever is
  holding the thread. The run you did here still comes first, which is why
  "run the suites that cover what changed" above is the part worth being
  strict about -- a queued run that fails drops the PR and delays the ones
  behind it, and it is the slow way to learn something a focused local run
  already knew.
- The PR's author queues it as soon as the local run passes on the platforms
  the change can reach. Nobody else is waiting to merge it. A PR left open,
  unqueued, for a run on its branch to turn green is how ten of them came to
  sit unmerged for a day (17 November) while their runs queued and were
  cancelled.

## Work Avoozl runs

An Avoozl assignment names a task in an approved spec, its branch and its
start commit. It comes from the old Avoozl driver, and only its PRs still open
use these rules; new work follows "Work-loop sessions" below. Its worker follows these rules where they differ from "Making
changes" and "Verification" above.

- Work in the task's worktree on the assigned branch. Implement and test the
  task's acceptance criteria, and nothing past them.
- Run `./bin/nupp fmt --write` on changed code and `scripts/test-changed
  origin/BASE` before each push, where `BASE` is the assignment's
  `destination.base`.
- Before pushing, check that the claim ref
  `refs/avoozl/claims/<spec>/<task>/<generation>` in the tracker still
  exists and that its commit's message names your attempt. Stop on a
  missing or changed claim or a material spec change.
- Push to the assigned branch by name, without force, and open or update its
  PR to the assignment's `destination.base`: `core-dev` for most tasks,
  `pe-integration` for `nupp-pe` ones. Write `Part of nupp-lang/nupp#N` for
  the spec issue in the body, never `Closes`.
- Leave the boxes in `specs/` alone; Avoozl ticks them. Don't merge the PR;
  the driver or a person lands it. Never start a PR or issue comment with `/avoozl`.
- On a stop request, stop and keep the branch and PR. Return the attempt ID,
  PR URL and head commit, or the blocker, to whoever dispatched you.

The final check before an epic lands is a duplication pass. Run `./bin/nupp
duplicates` over the files the epic added or changed, together with the code
they sit beside. Fix the duplication that should be shared, and leave a
repetition only where sharing would couple things that change for different
reasons.

The same pass checks structure. A module that has grown past one concern, or
past roughly a thousand lines, is split along the seam it already has. A long
`if`/`elseif` chain that dispatches on a kind, an opcode or a tag becomes a
`switch`: a large `switch` is fast and easy to follow, and is preferred over
the chain. Use a table of handlers instead where the cases are contributed
from separate modules, plugin style, so adding one doesn't mean editing a
shared file. A function that needs comments to mark its sections is several
functions. Prefer the abstraction the compiler can see through, such as a
constant table or a closed record of functions, over one that hides cost
behind a dynamic lookup. Then land the epic's last task.

## Work-loop sessions

A work-loop session runs the Avoozl skills: `work-loop`, `spec-to-issues`,
`lens-review` and `issue-writer`. It follows these rules where they differ
from the sections above.

- Read the skills from a checkout of
  [mtdowling/avoozl](https://github.com/mtdowling/avoozl), under `skill/`,
  pinned to a commit on its `main`. Don't copy them into `.agents/skills/`.
- Task PRs land squashed through the merge queue: queue each with
  `gh pr merge N --repo nupp-lang/nupp --auto`. To take a moved `core-dev`,
  merge it into the branch. Never rebase or force push a pushed branch.
- Each CI run takes about an hour, so a session puts every task it builds
  from one spec group into one PR, up to `CHUNK_MAX` tasks, parallel
  siblings included. `(**PARALLEL**)` means the tasks may run side by side,
  not that each needs its own PR. Split a group only when two sessions
  really build its tasks at once. A PR under `SMALL_PR_LINES` changed lines
  whose group has another ready task takes that task in before it goes to CI.
- CI runs on ready PRs only, not on bare branches or drafts. Work on a draft
  PR runs the focused suites locally with `scripts/test-changed
  origin/core-dev`; CI runs once it is marked ready.
- Check a spec before you build from it. Before claiming its first task
  (none of its tasks landed or claimed yet), read the whole spec against
  current `core-dev` and every spec landed since it was written: is each
  task still needed, does it still fit the designs that landed, can its
  acceptance still be met, and does it clash with another open spec? Before
  claiming any later task, check that the task and its acceptance still hold
  after what landed since the spec's last task.
  - A fix that keeps the spec's goal, such as new wording or a changed task:
    edit the spec in a spec PR, re-sync its issues with `spec-to-issues`,
    then go on.
  - A spec that should be deleted or split, or whose goal or design should
    change: don't edit it. Add `hold` to the spec's parent issue with a stop
    comment that says what is wrong and the fix you propose, and tell the
    person who started the loop.
- Write `Closes #N` for the task issue in the PR body.
- Every PR into `core-dev` needs a passing `review` status, which a
  lens-review session in a fresh context posts on its head; a new push
  needs a new review. `core-dev` also requires every review thread to be
  resolved. A review is body-only; when one leaves a line comment anyway,
  resolve its thread once the push that fixes it is up.
- `hold` is the one label that keeps sessions off an issue or PR: push
  nothing for it until a person removes it.
- A task that touches macOS-specific paths, or whose issue or PR has
  `ci:macos`, runs on this repository's Mac lane, since CI runs no macOS for
  a branch. Other lanes take the rest.
- The red base step counts only a failing `required-ci` on a `core-dev` push.
  A failing nightly or measurements run gets its own fix and stops no other
  work.

## Avoozl settings

Work-loop sessions merge the base into a branch and never rebase or force
push it.

- `STALE_HOURS`: 12
- `CHUNK_MAX`: 4
- `LENS_CHECKS`: ci
- `SMALL_PR_LINES`: 200
- `SPEC_PR`: auto
- `BOARD`: off

A key or a section that is missing takes the default shown in the Avoozl
skills. A value from a session's seed wins over this file.

`STALE_HOURS` is long because a Nupp CI run takes about an hour.
`CHUNK_MAX` keeps a chunk PR to the three or four changes "Making changes"
batches behind one validation. `LENS_CHECKS: ci` makes the review read the
PR's CI results instead of building: it runs focused `./bin/nupp test SUITE`
calls only when it needs evidence for a finding.

## Speed

Commands reuse what the last one worked out, so a check of an unchanged
project answers in about the time it takes to start. The cache lives in the
build directory, is plain data, and is never load-bearing: deleting it, or
finding it corrupt, costs one slow command and changes no answer. `nupp
clean` removes it with everything else.

This means a slow command is worth reading rather than waiting out. A check
that takes a second is one that had to redo the project, and the usual reason
is an edit to an exported type declaration — that invalidates every module,
where an edit to a function body invalidates one. `nupp check --json`'s
`timing.compiledModules` says how many modules a given run actually redid
rather than leaving that to be inferred from how long it took, and
`timing.slowest` says where the time went either way.

The first full test run in a helper-created worktree also starts with the
originating checkout's suite timings, so its parallel shards are balanced from
the outset. Run `fixpoint` near completion when compiler sources changed; it is
a self-hosting verification, not part of the inner edit/check loop.
