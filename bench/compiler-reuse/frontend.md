# Cold check and lowering time

Measured on 2026-12-12 on the [baseline](baseline.md)'s host (Apple M5 Pro, 18
cores, 48 GiB, macOS 26.7.3) with four check, native and build workers. Every
build compiled the same sources, core-dev
[`499729b65`](https://github.com/nupp-lang/nupp/tree/499729b65), so a trial
differs only in the compiler that builds them. "Before" is the compiler built
from `499729b65`. "After" is the compiler built from this change at
`6d7965647`.

## What the profile showed

The baseline's cold check took 90.5 s of wall time, and its longest dependency
chain took 89.0 s. The check waits on that chain, not on worker count: the four
workers spent 237.4 s between them, 59 s each. Of that worker time, 69.4 s went
to `record`, the catalog records a worker builds after checking each module of
the compiler program: its requests, forwarded exports, reflection witnesses and
piece keys. A worker sent a component's interface back only after its records,
so every component on the chain also waited for its own records before its
readers could start.

The change sends the interface first. In cold compiler discovery, the
coordinator releases a component's readers as soon as its interface arrives,
then asks the same worker for the records (`records` request in
`nupp.tools.build.parallelcheckservice`). The records come from the same live
trees and session, so their content is unchanged. The component stays
outstanding until they arrive, because what they reach can still add modules to
the check.

## Clean self-build

Each trial is a cold `scripts/core-self-build` with an empty
`NUPP_CACHE_HOME` and an empty `build/`. The builder sits at an
installed-generation path, so the piece store keys pieces as the launcher's
cold build does. Lowering is the cold catalog's describe, prepare and emit wall
time. Semantic is summed over the four workers. Busiest lane is the most module
trees one lane described. Moved is how many modules lowering placed on another
lane than the one that checked them.

The measured change is `6d7965647`: interfaces go back before catalog records,
and after checking, lowering moves one-module components off the busiest lane
(`parallelcheck.balanceLowering`) to a lane that already holds every interface
they read, which checks them again and lowers them there. Every build in this
section produced the same compiler bundle (SHA-256 prefix `1e7627447eaf0fbf`).

Each pair ran in one hold of the machine's lock for heavy Nupp work, in
alternating order. Before each build the script waited until no other Nupp
compiler build or suite was running (`foreign=0` for every build), then up to
three minutes for a 1-minute load under 5. Load before is the 1-minute load
when the build started; processes outside Nupp kept it above 5 for most builds.

| Pair | Trial | Load before | Check wall s | Longest chain s | Lowering s | Check + lowering s | Semantic s | Busiest lane | Moved | Build wall s |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| | baseline (`44f2fd7ac`) | | 90.5 | 89.0 | 86.3 | 176.8 | 142.7 | | | 238.3 |
| 1 | before | 8.65 | 90.5 | 89.1 | 92.5 | 183.0 | 140.4 | 229 | | 224.8 |
| 1 | after | 9.83 | 78.5 | 71.8 | 83.5 | 162.0 | 141.2 | 236 | 31 | 203.1 |
| 2 | after | 6.61 | 74.3 | 67.6 | 81.9 | 156.2 | 134.6 | 211 | 25 | 196.8 |
| 2 | before | 5.44 | 88.5 | 87.0 | 76.6 | 165.1 | 134.7 | 224 | | 205.9 |
| 3 | before | 25.00 | 82.2 | 81.2 | 87.6 | 169.9 | 127.1 | 216 | | 215.2 |
| 3 | after | 6.65 | 83.3 | 75.8 | 91.9 | 175.2 | 145.5 | 228 | 27 | 218.4 |
| 4 | after | 4.75 | 70.1 | 63.8 | 77.9 | 148.0 | 124.0 | 268 | 29 | 190.9 |
| 4 | before | 7.77 | 89.3 | 88.5 | 80.9 | 170.2 | 138.7 | 231 | | 212.2 |
| 5 | before | 28.94 | 84.6 | 83.5 | 70.6 | 155.2 | 129.9 | 216 | | 195.4 |
| 5 | after | 10.36 | 76.2 | 69.0 | 90.0 | 166.2 | 137.0 | 250 | 25 | 208.1 |

Medians over the five pairs:

| | Before | After | Baseline |
| --- | ---: | ---: | ---: |
| Check wall s | 88.5 | 76.2 | 90.5 |
| Lowering s | 80.9 | 83.5 | 86.3 |
| Check + lowering s | 169.9 | 162.0 | 176.8 |

- The after median of check plus lowering (162.0 s) is below the baseline
  (176.8 s) and below the paired before median (169.9 s). After is lower in
  pairs 1, 2 and 4; in pairs 3 and 5 the before run is lower.
- The check is shorter in four of five pairs, and its median drops 12.3 s.
  Lowering moved 25 to 31 modules in each after build, and its median is
  2.6 s above the before median, against about 20 s above in the earlier
  trials without balancing (`05ecbc702` and `39878f215`, which these
  trials replace).
- Busiest lane counts trees described, which includes the moved modules and
  the support trees a lane loads, so it is higher after even where lowering
  is balanced.

`nupp fixpoint` at `6d7965647` reports that the core compiler emits itself
and its runtime outputs byte-identically (stage 3 compiler bundle
`c35b49acb01db19a69daec7673bef9c3953c3397adadd62be2dd45b107432542`).

## Incremental self-build

After each clean build, the private body edit from the baseline
(`nupp.cli.internal.terminal`) was built with the warm cache. That build takes
the retained-module path, which this change does not touch: it checks and
lowers one module.

| Trial | Modules redone | Setup s | Lower s | Worker s | Build wall s |
| --- | --- | ---: | ---: | ---: | ---: |
| baseline (`44f2fd7ac`) | 1 of 663 | 2.4 | 0.8 | 3.9 | 67.6 |
| before 1 | 1 of 663 | 5.6 | 1.2 | 9.0 | 102.8 |
| after 1 | 1 of 663 | 1.8 | 0.8 | 3.0 | 65.5 |

The before run shared the machine with the other self-build, so the gap
between the two runs is load, not the change. The after run's check and
lowering (3.0 s of worker time) is lower than the baseline's 3.9 s.

## Reproduce

Build both compilers, put each at an installed-generation path
(`DIR/.nupp/core-cli/HASH/`, where `HASH` is 64 hex digits), then in a checkout
at `499729b65` run, with `BUILDER` one of the two:

```sh
NUPP_CACHE_HOME=$(mktemp -d) NUPP_CORE_BUILD_JOBS=4 NUPP_NATIVE_JOBS=4 NUPP_CHECK_JOBS=4 \
NUPP_PARALLEL_CHECK_TRACE=1 sh scripts/core-self-build core BUILDER/runtime BUILDER/compiler.bundle OUT
```

Move `build/` aside first for a clean build. For the incremental build, keep the
cache and `build/`, apply the baseline's body edit and run the same command.
The trace's `cold check wall`, `cold catalog wall time` and `parallel cold
check` lines hold the numbers above.
