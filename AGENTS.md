# Agent guidance

Nupp provides language-aware CLI tools for working on `.nupp` source. Run
commands from the repository root with `./bin/nupp`.

Repository skills live in `.agents/skills/<name>/SKILL.md`. Keep them there
rather than in client-specific skill directories.
For C changes, use the [Nupp C style skill](.agents/skills/nupp-c-style/SKILL.md)
and its pinned formatter.

## Making changes

Do changes in a worktree. When finished, merge the trunk, `main`, into
your branch, resolve conflicts, push your branch and land it through the
merge queue (see "Verification" below). Never rebase or force push a pushed
branch: the queue squashes each PR into one commit.
When complete, delete the worktree unless the session removes it (see
"Worktree setup"). Leave no attribution in commits,
do not use conventional commits, use imperative language, and keep commit
lines under 72 characters.

Before every commit, run `./bin/nupp fmt --write` on all changed code files.

Land one PR per spec or goal, whatever its size. Fold small related fixes
into it. Each CI run costs far more than a bigger diff. Keep each change
in a separate, buildable, formatted commit. Run the union of their
affected checks once on the finished PR before pushing; that run validates
its tip, not every earlier commit. Bisect a failing PR by commit. Open a PR
of its own only for unrelated work, a spec revision that the work loop's
"Check the spec" step requires, or a fix `main` needs now, such as a red
base.

The trunk moving underneath you while you integrate, and the merge that follows,
is the expected, natural consequence of other agents working in parallel out
of their own worktrees. Do not report this or call it out as needing
attention: it is not an incident. Only report when integrating surfaces an
actual incident — one that changes the design or implementation in a way
the original work did not anticipate. Adjusting code to resolve a merge
conflict does not on its own meet that bar.

### The stage-zero compiler

The compiler is written in Nupp, so the first build of a checkout is done by
another compiler: the core seed for this host named by the `STAGE0_CORE_*`
entries in `scripts/toolchain.pins`, fetched and verified against the digest
beside it by `scripts/toolchain stage0-seed` and cached once per machine.
Nothing about it is committed. `bin/nupp` asks for it only when the checkout
has no core compiler, and builds these sources with it into one
(`scripts/core-cli build`).

That imposes two rules. **`src/`, the standard library and the runtime beneath
them may only use language features the pinned image already understands**: a
feature you add today reaches the compiler's own sources a release later, once
an image carrying it is published and the pin moves to it. And **the runtime
must keep loading the pinned image's format** until the pin moves past it, so a
graph image format change keeps the previous decoder. `nupp fixpoint --runtime core` catches
both, because its first stage is built by that seed.

The same rule reaches the manifest. The pinned image reads only `nupp.lua`,
so each one is generated from the `package.nupp` beside it: edit that file and
run `scripts/manifests`. CI fails when the two differ. A manifest
key the pinned image does not know about fails every build before anything is
compiled.

A command rebuilds the compiler when its sources changed. If that build
fails, `fmt`, `run`, `lsp` and the like run the last compiler that did build
and say so. `test`, `check`, `fixpoint` and `--version`, and every command in
CI, fail instead, since the old compiler's answer says nothing about the
change. `NUPP_CORE_FALLBACK=1` lets them run on it, for a check of source
while the compiler is broken. To build as a step of its own, run
`./bin/nupp --version`: it exits nonzero when the build fails.

### Worktree setup

Use the repository helper so a new worktree seeds the content-validated
compiler cache and test timings, reuses the repository-wide toolchain cache,
and turns the formatting hook on:

```sh
./scripts/worktree example-task /private/tmp/nupp-example-task origin/main
```

Use task-specific branch and directory names. Never replace an existing
cache path; inspect it instead. Run subsequent Nupp commands from the task
worktree. Removing the completed worktree removes its local seeded caches, not
the repository-wide native cache.

Remove your own worktree once its work has landed on `main`, and not before: a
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
- `./bin/nupp bc FILE` prints the core bytecode a file compiles to, beside the
  source line each instruction came from.
- `./bin/nupp grep NAME` finds a definition and every use of it, by type
  rather than by text: `./bin/nupp grep File.close`. `--callers` lists the
  functions that call it, `--show` prints the definition and `--outline` a
  type's members. Reach for it before `rg` when you know a name.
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
truly needs a concerted followup, add it to a spec as a task.

## Verification

`scripts/test-changed [REF]` validates the union of the CI surfaces reached by
commits since `REF` (default `origin/main`), staged, unstaged, and untracked
files. It uses the CI classifier, runs each selected group once, and runs
fixpoint when selected. When every changed path is an existing suite file under
`tests/`, it runs those suites, the suites that require or load them, and the
two suites that check suite records (`cichangeclassifiertest` and
`testcachetest`). `--list-suites` previews the selection; `--fresh`
forces execution instead of passing-result reuse. Markdown and CSS changes
call for direct inspection. Compiler changes still select broadly.


`.githooks/pre-push` refuses a push carrying source `nupp fmt` would rewrite, or
a module path spelled inline that the `inline-module-path` lint would turn into an
import, asking only about the files that push adds or changes. The nightly run holds the whole
tree to the same lint with `nupp check --deny inline-module-path`. `scripts/worktree` points
`core.hooksPath` at it; an existing checkout enables it once with

```sh
git config core.hooksPath .githooks
```

It is the one CI failure that never needs judgement — there is a single
formatted spelling and `nupp fmt --write` produces it — and the one most worth
catching here, because several worktrees land on one trunk through one merge
queue, and a queued run that fails on it holds up the PRs behind it. `git push
--no-verify` skips it, and then only the nightly run asks.
The hook never builds. When the compiler isn't built from the current
sources, as after a merge, it says so and skips the checks that need one.

C is laid out as PUC-Rio Lua's own C is (`.clang-format`): two-space
indentation, braces on the line that opens them, `else` on the line after the
closing brace, and a space between a function's name and its parameters where
it is defined. The body of every `if`, `else`, `for`, `while` and `do` is a
braced block, even a single statement. Within a function, a blank line goes before and after each `if`,
`for`, `while`, `switch` and `do`, and before each `return` that follows other
statements, except where the statement opens or closes its block
(`.uncrustify.cfg`). `scripts/format-c --write` writes both, the hook refuses a
push carrying C it would rewrite, and `required-ci` checks the same whenever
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
  reach. CI builds and tests nothing for a pull request, on any platform; the
  nightly run is the backstop. A change that cannot behave
  differently, such as most checker, compiler and library work, does not need
  this. A failure that appears only
  under emulation (x86-64 on ARM, for one) is checked against CI before the
  code is changed for it.
- `./bin/nupp fixpoint` verifies that the compiler image rebuilds itself
  byte-identically, starting from the pinned stage-zero image. CI runs it
  only in the nightly run, so run it locally once before a pull request
  that changes compiler sources lands, on its final commit.
- A pull request and the merge queue run only `.github/workflows/checks.yml`:
  the author checks, the CI coverage map and C formatting. It takes seconds,
  builds nothing, and is the `required-ci` status. The local run is what shows
  a change works, on each platform it can reach.
- `.github/workflows/compiler.yml` runs everything else each night on `main`:
  every suite on every platform, the fixpoint, the external corpus, the
  benchmark runner, the GPU adapters and the C proofs. Its failures are listed
  in one issue, "Nightly failures"; fix them forward. Start it by hand with
  `gh workflow run compiler.yml --ref BRANCH`, as for a compiler release.
- `.github/scripts/classify-changes.nupp` names the surfaces a path reaches,
  which is how `scripts/test-changed` and `scripts/validate-local` pick what to
  run. `tests/tools/repository/cichangeclassifiertest.nupp` and
  `.github/ci-coverage.json` hold the classifier, the nightly workflow and the
  test groups to one account of what is covered.
- `docs/grammar.abnf` is the grammar. A change to the syntax changes it and
  `scripts/grammar/cases.txt` together, and `scripts/seed-run scripts/script.nupp
  scripts/grammar/check.nupp` holds the grammar to the cases, as `required-ci`
  does when either changes.
- Land finished work through a pull request into `main`. A ruleset holds
  `main` to a merge queue, so a direct push to it is refused. Push your
  branch by name, open its PR, and queue it at once with
  `gh pr merge N --repo nupp-lang/nupp --auto`. The queue runs the short
  checks on the PR merged with everything ahead of it and merges it when
  `required-ci` passes. Nothing after your local run catches a broken suite
  before it is on `main`, so be strict about "run the suites that cover what
  changed" above.
- The PR's author queues it as soon as the local run passes on the platforms
  the change can reach. Nobody else is waiting to merge it. A PR left open,
  unqueued, for a run on its branch to turn green is how ten of them came to
  sit unmerged for a day (17 November) while their runs queued and were
  cancelled.

## Testing

Write a test as a direct, in-process call. Do not add a test that starts a
process, such as `nupp build`, a CLI subprocess, a shell `mkdir`, `cp` or `rm`,
or `os.execute` or `io.popen`, when a direct call can check the same behavior.

Start a process only when the test is about the CLI or the process boundary
itself: argument parsing, exit codes, stdout and stderr, or signals. When you
touch a test that starts a process it does not need, convert it to a direct
call.

Process starts are slow, slowest on Windows, and they take most of the time in
Nupp's long CI jobs.

## Landing an epic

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

A work-loop session runs Avoozl's `work-loop` and `spec-to-prs` skills.
It follows these rules where they differ from the sections above.

The owner waives all Avoozl reviews for every PR into `main`, including
new pushes, resumed PRs and finished specs. Skip review sessions, review
logs and the `review` status. Do not ask for a waiver on each commit.
Keep acceptance checks, local validation, CI, holds and manual decisions.

- Read the skills from a checkout of
  [mtdowling/avoozl](https://github.com/mtdowling/avoozl), under `skill/`,
  pinned to commit `90799962b73cf5f764fadfc8d413242f7a054b32`. Don't copy them into
  `.agents/skills/`.
- Every PR a session opens, a phase PR, a small PR or a red base fix,
  lands through the work loop's `land` script, which marks it ready and
  queues it in `main`'s squash merge queue, in place of the
  `gh pr merge` step above. To take a moved
  `main`, merge it into the branch. Never rebase or force push a pushed branch.
- CI runs on ready PRs only, not on bare branches or drafts. A draft PR
  runs the focused suites locally with `scripts/test-changed
  origin/main` before each checkpoint push; CI runs once it is marked
  ready.
- Build the whole phase in its PR and land it once every task is ticked
  and green. Don't land a phase PR partway to save waiting. Land it early
  only when the rest is blocked, such as on a `Depends on spec:` phase
  or a `(**MANUAL**)` task. Verify the tasks the PR ticks and that `main`
  works without the rest. The phase stays open. After deleting the landed
  PR's local branch, claim the phase again for what is left.
- With `PR_SCOPE` `spec`, a phase PR goes on into the spec's next phase
  once one is done, up to the whole spec, and stops taking phases where
  the work loop's
  [Build the phase](https://github.com/mtdowling/avoozl/blob/90799962b73cf5f764fadfc8d413242f7a054b32/skill/work-loop/SKILL.md#build-the-phase) step 6 says. Split a spec into phases where
  a reader should see the steps, not to keep PRs small.
- Fold a related fix into the phase PR you are building as a ride-along
  fix, its own commit and a line in the body's `## Fixes` section, as
  [Ride-along fixes](https://github.com/mtdowling/avoozl/blob/90799962b73cf5f764fadfc8d413242f7a054b32/skill/rules.md#ride-along-fixes) says, rather than
  opening a small PR. A fix that opens a one-way door, or that `main`
  needs now, such as a red base, still gets its own PR.
- When several phases are open, take the one that comes first in the
  [landing order](specs/todo/planning/rewrite-core.md#landing-order).
  The order is a priority. Between specs, only a `Depends on spec:`
  bullet makes a phase wait.
- Check a spec before you build a phase from it, as the work loop's
  [Check the spec](https://github.com/mtdowling/avoozl/blob/90799962b73cf5f764fadfc8d413242f7a054b32/skill/work-loop/SKILL.md#check-the-spec)
  says.
- `main` requires every review thread to be resolved. Once the push
  that fixes a finding is up, reply on its thread and resolve it.
- A PR that touches macOS-specific paths runs on this repository's Mac lane,
  since CI runs no macOS for a branch.
  Other lanes take the rest.
- The red base step has no `main` push run to read. A failing nightly or
  measurements run gets its own fix and stops no other work.

## Avoozl settings

- `INTEGRATION_MODE`: github
- `LOCAL_VALIDATE`: scripts/validate-local
- `LOCAL_BATCH_MAX`: 4
- `PR_SCOPE`: spec
- `REVIEW_MODE`: waived

GitHub lands the PRs while Avoozl runs in shadow. On the coordinating
host, follow [local integration](https://github.com/mtdowling/avoozl/blob/90799962b73cf5f764fadfc8d413242f7a054b32/skill/work-loop/local-integration.md#shadow-validation)
with the merge group's exact run ID and the validator on the base.
Compare the required jobs, cases, results and elapsed time, including
retries and runner waits. Exclude canceled, superseded or incomplete
runs from speed comparisons. Keep failed checks visible.

Group related work before CI when possible. Keep the changes separately
buildable and validate their union. Count each landed PR once and track
ready-to-merge time separately from the number of tasks it completes.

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
the outset. Run `fixpoint` once per pull request that changes compiler sources: on the
final commit, on one machine. For the commits in between, a normal build and
the affected suites are enough, since nothing in between ships. Building a
pinned compiler (`--package-seed`) already includes a fixpoint, so do not run
another beside it. It is a self-hosting verification, not part of the inner
edit/check loop.

A `nupp check` that gates a merge starts from emptied caches. The cold build
fills the cache `nupp check` reads, so a check run after it can repeat answers an
older compiler gave and pass code the new compiler rejects. Empty the check
cache and the compiler cache first.
