---
repo: nupp
category: Testing
projected: true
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
    - [ ] `test-package-cpu-time` Measure per-package CPU time
      - Use ordinary authoritative suite runs to test the 60 CPU-second budget. Record package CPU and wall time separately.
    - [ ] `test-suite-validation-time` Measure and reduce full-suite and batch validation times
      - Measure the full suite with a warm compiler and a fresh test run. Preserve affected validation when reducing setup or invocation cost.
      - The full suite with a warm compiler and a fresh test run, and a batch validation with a warm compiler, each finish within 10 minutes on the recorded runner, or `docs/evidence/test-validation-time/README.md` names the revision, runner, cache mode and the remaining cost.
  - [ ] `test-stage-zero-pin` Measure the next stage-zero pin transition
    - Record real publication, verification and fixpoint times with the resulting source revision.
  - [ ] `test-shared-and-packs` Share test infrastructure, then add the conformance packs
    - [ ] `test-shared-coverage` Preserve coverage when sharing test infrastructure
      - Keep one implementation of shared runner, selection and cache logic. Preserve runtime, reference, stress and bootstrap obligations on the affected targets.
      - Shared runner, selection and cache logic live in one module, and `nupp test --list-suites` lists the same runtime, reference, stress and bootstrap suites before and after the change.
    - [ ] `simd-pack-manifest` Lay out the SIMD pack manifest and suite registration
      - `tests/integration/simd/` holds one manifest file per pack, and `tests/groups.lua` and `.github/ci-coverage.json` select every `simd*test` suite there, so each pack below adds only its own files under that directory.
    - [ ] `simd-packs-on-core` Run the SIMD obligation packs on the core (**PARALLEL**)
      - [ ] `simd-pack-species` Run the species inventory pack
        - Every public element and species runs one small kernel with native-entry evidence.
        - Every obligation has a passing named witness on the core or records missing hardware coverage.
        - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
      - [ ] `simd-pack-operations` Run the operation semantics pack
        - Each operation runs per legal type category and implementation class with authored edge values.
        - Every obligation has a passing named witness on the core or records missing hardware coverage.
        - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
      - [ ] `simd-pack-representation` Run the representation boundaries pack
        - The pack covers single vectors, exact and remainder composites, preferred species, 64-lane masks, gather and scatter, field pairs, and vector-ceiling and frame-width limits.
        - Every obligation has a passing named witness on the core or records missing hardware coverage.
        - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
      - [ ] `simd-pack-conversions` Run the conversion matrix pack
        - Every legal conversion pair runs once, plus one witness per distinct implementation class.
        - Every obligation has a passing named witness on the core or records missing hardware coverage.
        - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
      - [ ] `simd-pack-tails` Run the tail semantics pack
        - Every tail runs on representative species, and structural boundaries run on the rest.
        - Every obligation has a passing named witness on the core or records missing hardware coverage.
        - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
      - [ ] `simd-pack-backend-dialect` Run the backend dialect pack
        - One compact unit per emitting backend holds every distinct emitted construct.
        - Every obligation has a passing named witness on the core or records missing hardware coverage.
        - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
      - [ ] `simd-pack-platform-abi` Run the platform and ABI packs
        - One platform and ABI pack runs per required system.
        - Every obligation has a passing named witness on the core or records missing hardware coverage.
        - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
      - [ ] `simd-pack-algorithm-differentials` Run the algorithm differential packs
        - One algorithm differential runs per backend or tier that can change the algorithm.
        - Every obligation has a passing named witness on the core or records missing hardware coverage.
        - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
    - [ ] `wasm-pack-on-core` Run Wasmtime semantic packs and a browser delivery pack
      - [ ] `wasm-semantic-packs` Run the Wasm semantic packs on a pinned Wasmtime host
        - A test-only Wasmtime host on a pinned LTS line keeps one engine alive per pack and builds each pack once per distinct lowering.
        - Run the full SIMD and scalar Wasm semantic packs on Linux, macOS and Windows.
      - [ ] `wasm-browser-pack` Run the browser delivery pack
        - Run a browser pack that covers packaging, the worker, JavaScript transport and loading.
