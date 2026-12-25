# Compiler rewrite handoff (2026-12-25)

The goal: land the whole compiler rewrite in the landing order of
`specs/todo/planning/rewrite-core.md`. That's stage 1: performance-gates,
editions-and-migration, test-suite-reset, core-interpreter,
incremental-core, stencil-tier, optimizing-tier, owned-backend-arm64 and
collector-and-barrier. The owner waived reviews and approves landing; post
the `review` status on every pushed head. Each draft PR's `## State` is
the detailed record for its branch. This file is the map.

## Draft PRs in flight

| PR | Branch | Spec, phase | Tip | Stacks on |
| --- | --- | --- | --- | --- |
| #1072 | `interp-lower-core` | core-interpreter: interp-lowering, interp-handlers | 7365b72d8 | main |
| #1079 | `interp-vector` | core-interpreter: interp-handlers-vector, interp-handlers-suspend, frame identity | 0171c5308 | #1072 |
| #1083 | `interp-memory` | core-interpreter: interp-handlers-memory, interp-lower-placement, interp-handlers-calls | e8e858ae4 | #1079 (merges it) |
| #1088 | `interp-generics` | core-interpreter: interp-lower-generics | d8272b281 | #1083 |
| #1075 | `incr-flat2` | incremental-core: incr-flat | ff599f0c9 | main |
| #1076 | `suite-reset-retire` | test-suite-reset: suite-reset-port, then suite-reset-runner | 4e0c12d63 | main |

`suite-port-b` is fully merged into `suite-reset-retire`, so don't use it.
`interp-typed-sections-wip` (05f936bcc, no PR) is the unfinished DescriptorV5
loader, cut from `interp-memory`. It passes `check`, but nothing has built
or tested it. Merge it into `interp-memory` to carry on.

Merged this session: #1063, #1066–#1069, #1073, #1074 (incr-engine),
#1080, #1081 (frame symbol is corepiece's definition key), #1082
(core-oob-read: a refused typed result raises a catchable guest error),
#1084 (compiler checks listed in member specs), #1085 (`nupp migrate`
renames `tests/groups.lua`).

Spec revisions also merged: #1086 (typed sections in the catalog: DescriptorV5) and #1087 (incremental-core: lazy arrays, identity compares until incr-bodies). No spec PR is open.

## Latest local validation

Batches merge the branches above onto `origin/main` and run one build and
one `test-changed`:

- **Batch 5:** main + incr-flat2 95776be5c + interp-vector 3bca58786 +
  suite branches. Build ok, 6,635 tests, 26 failed. Every failure is fixed
  on the current tips:
  - F64X2 lanes were converted numerically instead of moved as bits;
  - float params and results at PE leaf boundaries;
  - the suspend case returned a pack;
  - perfbudget was at 2,067 of 2,048 KB.
- **Batch 6:** main + incr-flat2 2b87a14e4 + interp-memory 8c7af633f +
  suite-reset-retire + suite-port-b.
  - Build ok (after fixing the 200-local limit in `chunkopcodes.nupp`),
    and `peunitstest` 41/41.
  - `test-changed` was stopped for the handoff after the driver tests (27/27) and the first ~75 isolated suites, with no failures so far. Its ~90-minute run never finished, so batch 7 is the first full run on these tips.
- **Not yet run anywhere:** fixpoint on any batch containing these
  branches, Windows, macOS, and the GPU jobs, which are the only check of
  the ported `gpudevicetest`.

## Next steps, in order

1. Run batch 7 on the current tips of all six branches: build,
   `peunitstest` record then check, `test-changed`, fixpoint. Confirm:
   - perfbudget is under 2,048 KB/module (expected ~1,995);
   - `conformancevectortest` F64X2 passes;
   - `conformancesuspendtest` snapshot cases pass;
   - `testrunnertest` and the two core-units helper modules pass.
2. Land `incr-flat2` (#1075): all four incr-flat tasks are ticked and
   #1087 has merged. Land it once batch 7 confirms perfbudget at its tip,
   then start incr-declarations on a new branch from main.
3. interp-memory: build the typed-sections loader (catalog DescriptorV5,
   per the typed-sections spec revision), batch it, then switch CALLC,
   PANIC and ANYCAST.REF over to it.
4. test-suite-reset: the runner port (plan in #1076's State).
5. incremental-core: incr-declarations. core-interpreter: interp-dispatch,
   interp-conformance, interp-comptime, interp-deletions. Then
   stencil-tier and the later specs.
6. Manual tasks for the owner: `gates-baseline-runs` and
   `gates-bars-approval` (need the M5 Pro and an x86-64 host), and
   `edition-metatables-landed` / `edition-seed-release`.

## Rules learned the hard way

- **The builder's old generator:** a checkout is built by an older
  compiler running its own copy of the handler generator. CI's PR and
  merge-queue builds use trunk's builder. Every handler family must pass
  the old binding-time rules: hot-load `nupp.build.declarations` from the
  image and diff the generated `step.nupp` (the `oldgen` probe). Put new
  declaration keys where an old generator doesn't read them (vector
  registers live under `vectors`).
- **Native leaves:**
  - PE native-leaf helpers take and return integers only, never float64;
    float math inside a body is fine;
  - a leaf can't call another managed helper, so pass computed values in;
  - use only intrinsics nativegraph lists;
  - the old builder's C emitter has no numeric `for`, and the rules refuse
    `while`, so write lanes out straight-line.
- **Runtime source order:** define a function before any function that
  calls it. The native unit can't resolve a forward call ("unresolved
  service call").
- **200-local limit:** a module's top level holds at most 200 locals.
  `chunkopcodesgen` names only the typed opcodes the runtime reads
  (`NAMED_TYPED`); match the rest by id.
- **PE unit answers:** a PR that adds runtime functions must commit their
  recorded answers in `tests/compiler/pe/unitanswers.txt.gz`. Run
  `NUPP_PE_RECORD_UNITS=1 ./bin/nupp test peunitstest` in a batch, then
  copy only that PR's new `unit …` blocks into its branch's file (sorted,
  `gzip -9n`). #1082 failed CI until this was done.
- **Shared test bookkeeping:** `tests/groups.lua`, `tests/triage.nupp` and
  `tests/core/guests/runnerinventory.json` conflict between branches.
  Resolve them by union: groups word by word, triage and inventory row by
  suite name, preferring the `.nupp` path.
- **`typedruntest`:** #1076 ported it to `.nupp`, and #1072 adds four cases
  to the `.lua`. Whichever lands second carries them over, with `: nil`
  returns.
- **One heavy job per machine:** one build, `test-changed` or fixpoint at
  a time. Three at once hung this machine. Seed a new worktree's
  `.nupp/core-cli` from a built one and delete its `chunks` dir first.
- **Pushing:** never `git push --no-verify` on its own; run the pre-push
  hook with `NUPP_CORE_AUTO_REBUILD=0` so it doesn't rebuild the compiler.
  This machine's helper (below) does exactly that.

## This machine's helpers (recreate them elsewhere)

These lived under `/tmp` on the AL2023 aarch64 host and are not in the
repository:

- **Dev image:** Ubuntu 24.04 with clang, clang-format, clang-tidy, lld,
  cmake, libicu, nasm, node 24, python3 and **luajit**.
  `scripts/validate-local`'s driver tests need luajit. Commands ran as
  `docker run --rm -u $(id -u):$(id -g) -v /tmp:/tmp -w DIR nupp-dev:24.04
  sh -c 'export NUPP_CORE_AUTO_REBUILD=0; …'`.
- **Push helper:** it runs `.githooks/pre-push` in the image with
  `NUPP_CORE_AUTO_REBUILD=0`, then `git push --no-verify` from the host
  (the hook has already run), then posts the waiver status:
  `gh api -X POST repos/nupp-lang/nupp/statuses/$SHA -f state=success -f
  context=review -f description="Review waived by the owner"`.
- **Batch:**
  1. `scripts/worktree NAME DIR origin/main`, then merge the branches.
  2. `NUPP_CORE_SECOND_STAGE=1 sh scripts/core-cli build` (~25 min).
  3. `NUPP_PE_RECORD_UNITS=1 ./bin/nupp test peunitstest`, then
     `./bin/nupp test peunitstest`.
  4. `NUPP_LOCAL_TEST_JOBS=12 scripts/test-changed origin/main`
     (~90 min). It skips fixpoint if any suite fails.
  5. `./bin/nupp fixpoint --runtime core` (~25 min).
- **Probes** (hot-load scripts, run with `./bin/nupp run`), in
  `build/probe/` of the worktrees, not committed: `hotload.lua`,
  `regen.lua`, `genchunk.lua`, `oldgen.lua`, `decltest.lua`,
  `bctyped.lua`, `checkall.lua` (diffs checker diagnostics over every file
  against main's), `alloc.lua` (checker KB per module).

## Settled decisions (don't relitigate)

- Frame identity:
  - the symbol is corepiece's definition key (#1081);
  - the interface digest is recorded where the build knows it and empty
    for `load` chunks until incr-signatures;
  - descriptor V4 carries identity rows.
- Typed sections (spec revision from the interp-memory work):
  - one typed block in DescriptorV5 holds the C signature table, the
    type-id table, and the typed pools and layouts by function;
  - C signature descriptors live in today's string pool;
  - structs share the type-id table with kind `struct`;
  - `ANYCAST.REF` is one family that reads the row's kind;
  - record type ids link to classes through DescriptorV4 identity.
- Placement: a frame proof is a local escape check until the checker's
  proofs exist. Region placement waits for language syntax for region
  scopes.
- Snapshot cases go through `nupp.vm.snapshot`'s saveThread/loadThread.
  Don't widen `corecallvalues` to the raw snapshot internals.
- incr-flat:
  - the accessors may answer from the record tree, and the arrays are
    lazy, until `incr-delete-record-syntax`;
  - the checker keeps identity compares on interned types until
    incr-bodies;
  - perfbudget's budget stays at 2,048 KB; don't raise it.
- test-suite-reset:
  - checks are `tests/compiler/checks/NAME.json` with their own CI legs;
  - the runner configuration becomes a `groups.nupp` under `tests/`, in the subset
    luajit loads;
  - `nupp test` falls back to a project's `tests/groups.lua` until
    `nupp migrate` renames it;
  - `comptimetest` stays on the process allowlist (signals), and the lint
    should count `nupp.compiler.comptime.worker`.
