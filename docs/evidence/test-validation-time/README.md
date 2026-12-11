# Full-suite and batch validation times

The [cheap-to-change](../../../specs/done/testing/cheap-to-change.md) targets
are 10 minutes for the full suite with a warm compiler and a fresh test run,
and 10 minutes for a batch validation with a warm compiler. Neither is met on
this machine. This file names what each run cost.

## Runner

Apple M5 Pro, 18 cores, 48 GiB, macOS 26.7.3 (arm64), Apple clang 21.0.0.
Each run started only once the 1-minute load was under 1.8, a tenth of the
cores, and ran at `--jobs=6`. Other work on the machine raised the load to
about 6 by the end of each run, so the times are an upper bound.

## Results

| Run | Revision | Cache mode | Wall | CPU-seconds | Target |
| --- | --- | --- | ---: | ---: | ---: |
| Full suite | `9e9593d1a` | warm compiler, `--fresh` tests | 57m 09s | 15,825 | 10m |
| Batch tests | `0bbf2bbcd` | warm compiler, results reused when inputs match | 46m 17s | 12,887 | |
| Batch fixpoint | `0bbf2bbcd` | warm compiler | 9m 13s | 2,002 | |
| Batch total | `0bbf2bbcd` | | 55m 30s | 14,889 | 10m |

- **Full suite.** `./bin/nupp test --scope=all --fresh --jobs=6`. 5,792
  tests passed, 20 were skipped and 51 were not executed; none failed. Its
  suites ran in three lanes, by summed suite time: 82 isolated suites
  (5,262 s), 248 shared suites (6,103 s) and 110 shell suites (7,114 s).
- **Batch.** The three changes that landed together as `ba598e884` (#720),
  `ea9b8244e` (#729) and `0bbf2bbcd` (#728), validated the way
  `scripts/test-changed 0182a13e2` does it. The classifier selected `all` and
  `fixpoint`, since #720 and #728 change compiler sources.

## Remaining cost

- **A compiler change validates everything.** Its batch selected the whole
  suite, so the batch costs about what the full suite does.
- **A few suites set the floor.** In the full run, `bundletest` alone took
  967 s, and `peruntimestitchtest` 600 s. No split of the other suites brings
  the run under those.
- **Six jobs on 18 cores.** The run used 15,825 CPU-seconds in 3,429 seconds,
  about 4.6 cores on average. More jobs would cut wall time, at a cost the
  job cap here leaves out.
