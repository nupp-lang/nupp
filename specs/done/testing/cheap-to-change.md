---
category: Testing
projected: true
---

# Make Nupp cheap to change

## Design

Give a developer quick feedback during an edit, validate finished
batches with the affected checks, and keep release packaging separate.
The [native runtime](../runtime/native-core-landing.md#native-runtime-landing)
runs the packaged test runner. The
[CI reliability spec](../../todo/testing/ci-reliability-and-speed.md#native-core-ci-follow-up)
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

## Tasks

- [x] `test-cost-and-conformance` Measure test cost and share test infrastructure (**PARALLEL**)
  - [x] `test-package-timing` Measure focused packages and batch validation
    - [x] `test-package-cpu-time` Measure per-package CPU time
      - Use ordinary authoritative suite runs to test the 60 CPU-second budget. Record package CPU and wall time separately.
    - [x] `test-suite-validation-time` Measure full-suite and batch validation times
      - Measure the full suite with a warm compiler and a fresh test run.
      - The full suite with a warm compiler and a fresh test run, and a batch validation with a warm compiler, each finish within 10 minutes on the recorded runner, or `docs/evidence/test-validation-time/README.md` names the revision, runner, cache mode and the remaining cost.
  - [x] `test-stage-zero-pin` Measure the next stage-zero pin transition
    - Record real publication, verification and fixpoint times with the resulting source revision.
  - [x] `test-shared-coverage` Preserve coverage when sharing test infrastructure
    - Keep one implementation of shared runner, selection and cache logic. Preserve runtime, reference, stress and bootstrap obligations on the affected targets.
    - Shared runner, selection and cache logic live in one module, and `nupp test --list-suites` lists the same runtime, reference, stress and bootstrap suites before and after the change.
