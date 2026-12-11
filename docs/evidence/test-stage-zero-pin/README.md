# The seed.9 stage-zero pin transition

The first stage-zero pin to move after the
[cheap-to-change](../../../specs/todo/testing/cheap-to-change.md) spec was
written pinned the five native core hosts to
[`v0.0.15-core-seed.9`](https://github.com/nupp-lang/nupp/releases/tag/v0.0.15-core-seed.9).
Its builder lowers `native.enter`. This file times it from the first seed
build to the pin's fixpoint on `core-dev`, from GitHub's records of each run.
No step was timed by hand.

- **Seed source.** `cc7b8b3b5` for four hosts and `44db763dd` for Windows
  ARM64, which builds in its own chained run. Each asset's name carries its
  revision.
- **Resulting source revision.** `12b9cd287`, the squash of
  [#734](https://github.com/nupp-lang/nupp/pull/734) on `core-dev`.
- **Runners.** GitHub-hosted, with each build run's default cache.

## Timeline

All times are UTC on 2026-12-10 and 2026-12-11.

| Step | Start | End | Took |
| --- | --- | --- | ---: |
| Seed builds dispatched | 14:10 | | |
| Linux, macOS and Windows x64 seeds verified ([run](https://github.com/nupp-lang/nupp/actions/runs/48564620857)) | 14:10 | 17:11 | 3h 01m |
| Windows ARM64 seed verified, three chained runs | 14:11 | 21:25 | 7h 14m |
| Release published | | 21:29 | |
| Pin PR #734 opened, then PR CI ([run](https://github.com/nupp-lang/nupp/actions/runs/48652116158)) | 21:29 | 22:25 | 55m |
| Queued, then waited for its merge group to start | 22:36 | 23:06 | 31m |
| Merge group run ([run](https://github.com/nupp-lang/nupp/actions/runs/48669192308)), with fixpoint | 23:06 | 00:12 | 1h 06m |
| `core-dev` push run ([run](https://github.com/nupp-lang/nupp/actions/runs/48679568287)), with fixpoint | 00:13 | 01:04 | 51m |

| Span | Took |
| --- | ---: |
| Dispatch to release published | 7h 18m |
| Release published to merged pin | 2h 44m |
| Dispatch to merged pin | 10h 02m |
| Dispatch to the push run's fixpoint | 10h 53m |

The target is 30 minutes for a pin transition, including fixpoint. This one
took 10h 02m to the merged pin, about 20 times the target.

## Verification per host

The seed build verifies the three-stage native fixpoint, then packages the
seed. `prepare` provisions the toolchain first.

| Host | Prepare | Fixpoint and package | Result |
| --- | ---: | ---: | --- |
| Linux x86-64 | 36m 01s | 1h 12m 19s | verified |
| Linux arm64 | 22m 55s | 44m 28s | verified |
| macOS arm64 | 48m 27s | 2h 10m 50s | verified |
| Windows x86-64 | 0m 24s | 1h 25m 04s | verified; the later compiler package build failed, which the seed doesn't use |
| Windows ARM64 | | | see below |

Windows ARM64 builds one fixpoint stage per job and hands the state to the
next. Each run below failed, and the next resumed from saved state.

| Run | Took | Result |
| --- | ---: | --- |
| [48564829367](https://github.com/nupp-lang/nupp/actions/runs/48564829367) | 2h 11m 18s | stage 3 failed, after a 45-minute prepare |
| [48618921963](https://github.com/nupp-lang/nupp/actions/runs/48618921963) | 1h 04m 18s | stage 2 failed |
| [48641853690](https://github.com/nupp-lang/nupp/actions/runs/48641853690) | 49m 03s | verified; its stage took 41m 53s |

## Fixpoint after the pin

| Run | Fixpoint job |
| --- | ---: |
| Merge group, `12b9cd287` | 24m 29s |
| `core-dev` push, `12b9cd287` | 24m 55s |

## What the time went to

- **Seed verification is the critical path.** The slowest host, macOS arm64,
  needed 2h 59m of prepare plus fixpoint. Windows ARM64 needed three runs and
  7h 14m.
- **Waiting between steps.** The release went out 4 minutes after the last
  seed. The pin PR then spent 55 minutes in PR CI and 31 minutes waiting for
  the queue.
- **Fixpoint itself is not the cost.** Each fixpoint after the pin took about
  25 minutes, inside the 30-minute target on its own.
