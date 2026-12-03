---
repo: nupp
category: Runtime
---

# Native core landing

## Design

The native core rollout replaced the Rust executor on core-dev.
The [runtime spec](../../todo/runtime/nupp-native-runtime/nupp-native-runtime.md)
tracks post-landing work.

### Native runtime landing

On 2026-12-02 the owner accepted `nr-combined-acceptance`, called
`combined-acceptance` in this spec, for
[`e0b815c24bc79777a6c373be17a758d300dd89b2`](https://github.com/nupp-lang/nupp/commit/e0b815c24bc79777a6c373be17a758d300dd89b2).
That revision landed on `core-dev`. Generated C is the default on the five
supported bootstrap targets. The Rust executor, Cargo workspace and
Cranelift/CLIF paths were removed.

- macOS ARM64 passed 3,048 shared, 1,039 shell, 1,424 isolated and both
  single-worker `awaits-core` cases. The malformed-slot selection passed
  2,942 assertions and the named catalog CI selection passed 5,872
  assertions in normal and spill modes. The five previously hanging
  runner suites passed all 75 tests.
- All 25 macOS compiler and runtime outputs matched across three stages.
  The measured self-build took 388.04 seconds. A new seed passed a cold
  bootstrap. The SHA-256 digests are recorded below.
- The [published bootstrap pins](https://github.com/nupp-lang/nupp/blob/e0b815c24bc79777a6c373be17a758d300dd89b2/scripts/toolchain.pins)
  use verified native archives in seed releases .4 through .7.
- The macOS from-empty no-Rust proof passed in 1h00m23s cold and 32m42s
  warm, with 21 cases per pass, two offline relocations and a clean
  invocation audit. The [hosted no-Rust job](https://github.com/nupp-lang/nupp/actions/runs/46955427017/job/143729039288)
  passed too.
- The pinned Linux x64 VM passed all 131 native tests. The
  [Linux ARM64 fixpoint](https://github.com/nupp-lang/nupp/actions/runs/46960473712/job/143760909138)
  passed in 13m48s. [Windows x64 native CI](https://github.com/nupp-lang/nupp/actions/runs/46960473712/job/143756551299)
  passed. [Windows ARM64](https://github.com/nupp-lang/nupp/actions/runs/46947899012/job/143732523520)
  passed all 19 guest cases and 57 focused compiler cases with one skip.
- [Required post-push CI](https://github.com/nupp-lang/nupp/actions/runs/46960473712)
  finished with 40 successful jobs and four skips. All
  [four supplemental hosted macOS catalog shards](https://github.com/nupp-lang/nupp/actions/runs/46955427017)
  reached the 330-minute job limit. Their batch watchdogs fired
  after 14,280 seconds, and the jobs spent the remaining time
  retrying cases individually.

| Output | SHA-256 |
| --- | --- |
| macOS ARM64 seed archive | `e660336f893e6a9da5da98f32a6122a2469c8b7391a7bbd3b4ba2359b5bd1b31` |
| Compiler bundle | `32581ef2869098e45343c60b626cbf6cda82bb374006a4ca989c3cd892f1fb76` |
| Runtime | `70f38698aa74fcebaaae6d1a3fba878045cfc970efab409475a46a657ac35160` |

## Tasks

- [x] `combined-acceptance` Whole-core acceptance (**MANUAL**)
  - The owner resolves the recorded blocked state before confirming the acceptance below.
  - Full fresh suite, stress modes, supported platforms and three-stage compiler rebuild on the core. Current component success does not satisfy this gate.
  - The work meets the relevant [W6 The flip design](#design) criteria.
