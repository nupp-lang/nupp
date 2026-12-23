# Where a minor collection spends its time

`NUPP_ALLOCATION_STATS=1` now reports the collector's time by part:
`minnanos` is the share of `gcnanos` spent in minor collections, and within
it `rtnanos` walks the roots, `cdnanos` scans and settles the cards and
`swynanos` sweeps the young list. The rest of a minor collection is marking.

## Measurements

A `nupp check` of `src/nupp/compiler/pe/graphsimplify.nupp` with one worker
on arm64 macOS 26.6 (Apple M5 Pro, 48 GB), with the shipped generational
mode. The cold run starts from empty caches; the warm run reuses the
checked pieces of the module's dependencies.

| | Cold | Warm |
| --- | ---: | ---: |
| Wall time | 86.5 s | 15.8 s |
| Allocations | 53,947,630 | 10,213,223 |
| Promoted | 6,712,997 | 5,822,534 |
| Full cycles | 11 | 11 |
| Minor collections | 207 | 162 |
| Collector time | 3.17 s | 0.99 s |
| Minor collections | 2.85 s | 0.78 s |
| Roots | 0.02 s | 0.01 s |
| Cards | 0.08 s | 0.01 s |
| Sweeping the young list | 1.47 s | 0.13 s |
| Marking | 1.28 s | 0.63 s |

The collector takes 3.7% of the cold check and 6.3% of the warm one.

## A busy host inflates the collector's time

The timers read the wall clock. The same cold check on the same compiler,
taken while other builds held the host's processors and memory, reported
25.2 s in the collector of 139.3 s. User time was 85.5 s against 82.8 s in
the quiet run, and system time 19.1 s against 2.2 s: the sweep waits on
memory the system has compressed or paged out. A collector share measured
on a loaded host is not the collector's cost.

## Decision: no nursery now

A bump-allocated nursery removes the young sweep and makes allocation
cheaper. It cannot remove marking, which a copying nursery replaces with
copying the survivors. The sweep is 1.7% of the cold check and 0.8% of the
warm one, so the most a nursery could return here is under 2% of the run,
against a moving collector's audit of raw pointers, pinning, FFI, offsets
and persistence
([allocation elimination, A7](../../../specs/todo/performance/nupp-allocation-elimination.md#stages)).
The check workload does not call for it. Removing allocations pays twice
over, in the allocation and in the sweep, and is where the work continues.

The roots and cards together take 3% of a minor collection, so the
remembered set and card table need no tuning for this workload either.
