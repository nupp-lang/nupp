---
repo: nupp
category: Testing
---

# Make Nupp cheap to change

## Design

Give a developer quick feedback during an edit, validate finished
batches with the affected checks, and keep release packaging separate.
The [native runtime](../../done/runtime/native-core-landing.md#native-runtime-landing)
runs the packaged test runner. The
[CI reliability spec](ci-reliability-and-speed.md#native-core-ci-follow-up)
records the setup sharing and worker timing measured on the core.

### Feedback and validation

- Assign each test package a unit, component, integration or delivery
  scope. A test keeps its original behavioral obligation when it moves
  to a faster scope. Keep tests that require execution, resource
  lifetime, or a foreign runtime on that path.
- Select checks through the existing classifier with
  [scripts/test-changed](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/scripts/test-changed).
  Changes that reach compiler or runtime behavior can still need
  broad validation.
- Reuse passing test results only for identical declared inputs.
  Include the package, its module closure, compiler and provider
  identity, and result-affecting options and environment. Preserve
  exclusions for opaque inputs. A partial run cannot establish a
  complete-package pass. Measure the full suite with the result cache
  bypassed.
- Reuse costly fixtures where their lifetimes and failure paths are
  equivalent. A coherent batch can share one validation run while
  retaining separate, readable commits.
- Use the [stage-zero helper](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/scripts/advance-stage0)
  and record the next actual pin transition from publish through
  verification and the pin update.

### Measurement targets

| Metric | Target |
| --- | ---: |
| First failing case in a focused development run | 60 seconds |
| Focused loop for an ordinary leaf edit | 2 minutes |
| Batch validation with a warm compiler | 10 minutes |
| Full suite with a warm compiler and a fresh test run | 10 minutes |
| Stage-zero pin transition, including fixpoint | 30 minutes |

Record the exact revision, runner and cache mode. Keep aggregate CPU
time, wall time and queue time separate. The 60 CPU-second per-package
target needs CPU measurements rather than the runner's aggregate suite
wall time.

### SIMD and Wasm conformance packs

The packs cover independent obligations:

- **Independent packs, not a Cartesian corpus.** Species inventory (every
  public element and species runs one small kernel with native-entry
  evidence), operation semantics (each operation per legal type category and
  implementation class, with authored edge values), representation boundaries
  (single vector, exact and remainder composites, preferred species, 64-lane
  masks, gather and scatter, field pairs, vector-ceiling and frame-width
  limits), the conversion matrix (every legal pair once, plus one witness per
  distinct implementation class), tail semantics (every tail on representative
  species; structural boundaries on the rest), a backend dialect pack (one
  compact unit with every distinct emitted construct, per emitting backend),
  a platform and ABI pack per required system, and algorithm differentials per
  backend or tier that can change the algorithm.
- **A type or width repeats only when it selects different lowering or
  semantics,** and the manifest names that distinction. Branch coverage may
  reveal missing representatives; it never replaces the authored inventory.
- **Native and scalar routes in one case.** Both routes get the same inputs
  and an independently authored oracle; neither route is the other's oracle.
  Each keeps its own artifact identity and actual-entry counters.
- **Wasm semantics without a browser.** A test-only Wasmtime host on a pinned
  LTS line runs the pure SIMD and scalar Wasm packs on Linux, macOS and
  Windows, with one engine kept alive per pack and each pack built once per
  distinct lowering. One small browser pack covers packaging, the worker, the
  JavaScript bridge and browser loading; its results never stand in for the
  Wasmtime inventory.
- **Missing hardware is missing evidence,** not a waived or passing
  obligation. Witnesses come only from passing named cases.


## Tasks

- [ ] `test-cost-and-conformance` Measure independent test and delivery obligations (**PARALLEL**)
  - [ ] `test-package-timing` Measure focused packages and batch validation
    - [ ] `plan-9b449d527ce923e807` Measure per-package CPU time
      - Use ordinary authoritative suite runs to test the 60 CPU-second budget. Record package CPU and wall time separately.
    - [ ] `plan-ed9d28dc2f9510f057` Measure and reduce full-suite and batch validation times
      - Measure the full suite with a warm compiler and a fresh test run. Preserve affected validation when reducing setup or invocation cost.
  - [ ] `plan-ec1eda016b9ec04db5` Measure the next stage-zero pin transition
    - Record real publication, verification and fixpoint times with the resulting source revision.
  - [ ] `plan-d1136be09fdea868aa` Preserve coverage when sharing test infrastructure
    - Keep one implementation of shared runner, selection and cache logic. Preserve runtime, reference, stress and bootstrap obligations on the affected targets.
  - [ ] `simd-packs-on-core` Run the SIMD obligation packs on the core
    - Every obligation has a passing named witness on the core or records missing hardware coverage.
    - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
  - [ ] `wasm-pack-on-core` Run Wasmtime semantic packs and a browser delivery pack
    - Run the full SIMD and scalar Wasm semantic packs on Linux, macOS and Windows.
    - Run a browser pack that covers packaging, the worker, JavaScript transport and loading.

## Completed work

<details>
<summary>Earlier completion records</summary>

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-851589229f204baff0` Start from the surviving serde cases on the current core branch;
  - Start from the surviving serde cases on the current core branch; compare them with main and exclude the two retiring Lua-path cases.

- [x] `plan-3dfda3024d65ab2522` Classify each surviving case as component or integration
  - Classify each surviving case as component or integration. Factor the suite in an isolated worktree and preserve a small, portable diff.

- [x] `plan-9842803c4408513517` Move repeated semantic checks to an in-process component suite while
  - Move repeated semantic checks to an in-process component suite while retaining execution for runtime semantics and resource behavior.

- [x] `plan-f490ebde4bb6b47c1d` Keep one integration case per distinct end-to-end obligation.
- [x] `plan-ff0ed6a5a3d2f3b87f` Split surviving semantic cases into nested packages, eliminating repeated builds through real in-process execution.
- [x] `plan-790e17ad9f77822611` Preserve the existing positive and negative assertions, adding focused
  - Preserve the existing positive and negative assertions, adding focused regression cases where the rewrite changes coverage. A separate seeded defect campaign is not a prerequisite.

- [x] `plan-60e5c73793b0530926` Run the focused affected suites and land the pilot
  - Run the focused affected suites and land the pilot. Use the next relevant GitHub build's timings and existing case counts to assess the result; no extra full run is required solely for measurement.

- [x] `plan-5e74665e9f86cec5e4` Define scopes in this effort; record one owner and the core target
  - Define scopes in this effort; record one owner and the core target revision for the shared runner/group changes before implementing them.

- [x] `plan-5f0a679c5b5b087ddf` Add scopes to tests/groups.lua and --scope=NAME to the runner.
- [x] `plan-aad17a2c22259dc2f1` Make a suite with no scope an error, with a test.
- [x] `plan-25200dd07635630e90` Assign scopes to all suites.
- [x] `plan-a7e4d1dfaa907bcf03` Convert the twelve remaining surviving ordinary suites from the original
  - Convert the twelve remaining surviving ordinary suites from the original top twenty, using existing GitHub and runner timings. Preserve assertions and split packages toward the 60-second target. The seven retiring backend/embedding suites remain unchanged on main under the agreed migration boundary.

- [x] `plan-d4a09dfdea6d097b75` Report any package over the target in the timing summary.
- [x] `plan-ae1b794e26448472a2` Coordinate classifier edits with the core integration so both efforts
  - Coordinate classifier edits with the core integration so both efforts preserve the same surface meanings and coverage obligations.

- [x] `plan-fc555d5d27198fc9fb` Add scripts/test-changed [REF], using the CI classifier.
- [x] `plan-a102c2d2fa9904e277` Extend cichangeclassifiertest to cover the local mapping.
- [x] `plan-15e39839935bbbbb06` Document it in AGENTS.md under Verification.
- [x] `plan-1b52d6ae7de9eb7992` Record one implementation owner and target the surviving core runner,
  - Record one implementation owner and target the surviving core runner, dependency model and runtime/compiler artifact identities. Reuse its facilities; do not introduce a second Lua-specific cache or audit layer.

- [x] `plan-6efea170075c758edd` Define test packages in the runner; add inputs and cache = false to
  - Define test packages in the runner; add `inputs` and `cache = false` to `tests/groups.lua`.

- [x] `plan-4b942fa92f0e02324a` Compute package keys from directory digests, the static module closure, the compiler digest, and the environment set
- [x] `plan-4b656fa9f6ccb796b8` Store and look up entries; add cached status, --fresh, and the JSON
- [x] `plan-1187312b796d1515bd` Keep opaque subprocess and external-input packages uncached by default.
- [x] `plan-80c14662f110111a79` Test invalidation directly: change package files, helpers, declarations,
  - Test invalidation directly: change package files, helpers, declarations, compiler inputs, environment values and result-affecting flags; check that partial runs cannot populate a complete-package result.

- [x] `plan-2573a5370a4291f9d3` Add --audit as an on-demand diagnostic. Its absence of findings never
- [x] `plan-773f8ade81b0f45913` Enable the cache for explicitly covered packages once those focused correctness tests pass
  - Enable the cache for explicitly covered packages once those focused correctness tests pass. No week-long shadow trial is required.

- [x] `plan-5a3f4d8986c4f5c74b` Extend eligibility beyond the pilot
  - Extend eligibility beyond the pilot. Every existing package has a complete input contract or an explicit exclusion; real cached execution and direct invalidation checks cover the ordinary compiler and CLI rollout.

- [x] `plan-bacc5d3f1632cd58e7` Document it as a nupp test feature.
- [x] `plan-f193cc62e07e8024c4` Agree ownership with the core session and use its current image/seed
  - Agree ownership with the core session and use its current image/seed formats and publication prerequisites; do not implement competing pin automation against the historical Lua-only path.

- [x] `plan-4e41d0e45f92bf3de8` Add scripts/advance-stage0 through that owned integration path.
- [x] `plan-5626c0fc6a46c3e5d1` Update .agents/skills/cutting-a-release to point at it.
- [x] `plan-18b57e575e77f4d4d9` Add the batch rule to AGENTS.md under Making changes.
- [x] `plan-c2f150cad6c6a31886` Each landed stage preserves its affected correctness coverage and records the focused checks that ran.
- [x] `plan-569434ec7576222885` Compare subsequent normal GitHub job steps and expensive suites against
  - Compare subsequent normal GitHub job steps and expensive suites against the linked baseline, recording the revision, failures and timing limits; no separate benchmark campaign.

- [x] `plan-9037e5e7e394210bce` Cache invalidation tests pass for each eligible package class; packages with incomplete input contracts remain uncached
- [x] `plan-7eb33ca62e9b3bc2e2` Converted suites preserve their positive and negative assertions and
  - Converted suites preserve their positive and negative assertions and retain an integration case for every distinct end-to-end obligation.

</details>
