# Cold check and lowering time

Measured on 2026-12-12 on the [baseline](baseline.md)'s host (Apple M5 Pro, 18
cores, 48 GiB, macOS 26.7.3) with four check, native and build workers. Every
build compiled the same sources, core-dev
[`499729b65`](https://github.com/nupp-lang/nupp/tree/499729b65), so a trial
differs only in the compiler that builds them. "Before" is the compiler built
from `499729b65`. "After" is the compiler built from this change, at the
commit each round names.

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

Each trial is a cold `scripts/core-self-build` under the machine's lock for
heavy Nupp work, with an empty `NUPP_CACHE_HOME` and an empty `build/`. The
builder sits at an installed-generation path, so the piece store keys pieces
as the launcher's cold build does. Lowering is the cold catalog's describe,
prepare and emit wall time. Semantic, record and worker are summed over the
four workers. Max lane is the most module trees one lane described; that lane
lowers them all, so it sets the lowering wall time.

Round 1 measured the compiler from `05ecbc702`, which sends the interface
first. Round 2 measured the compiler from `39878f215`, which also leaves a lane
fetching its records visible to the scheduler as idle. In round 1 both builds
of a pair ran in one lock hold; pairs 1 and 2 ran while another worktree's
self-build ran outside the lock, at load averages of 12 to 20, and pair 3 at 5
to 8. In round 2 each pair ran in one lock hold, and each build waited (up to
20 minutes) for no other Nupp compiler process and a 1-minute load under 5.
No build reached that load. The load before each build is in the table. Other
sessions' processes outside Nupp kept the load from dropping further.

| Round | Trial | Load before | Check wall s | Longest chain s | Lowering s | Check + lowering s | Semantic s | Record s | Worker s | Max lane | Build wall s |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| | baseline (`44f2fd7ac`) | | 90.5 | 89.0 | 86.3 | 176.8 | 142.7 | 69.4 | 237.4 | | 238.3 |
| 1 | before 1 | 12-20 | 123.2 | 120.5 | 113.4 | 236.6 | 184.3 | 105.1 | 316.9 | 216 | 290.1 |
| 1 | after 1 | 12-20 | 88.9 | 81.3 | 89.4 | 178.3 | 164.5 | 73.6 | 265.5 | 227 | 224.6 |
| 1 | before 2 | 12-20 | 107.3 | 105.7 | 84.5 | 191.8 | 164.8 | 81.7 | 273.2 | 230 | 235.0 |
| 1 | after 2 | 12-20 | 89.6 | 81.4 | 102.5 | 192.2 | 164.3 | 77.9 | 267.6 | 242 | 236.0 |
| 1 | before 3 | 5-8 | 78.6 | 77.5 | 71.5 | 150.1 | 120.5 | 58.9 | 199.0 | 200 | 189.8 |
| 1 | after 3 | 5-8 | 68.9 | 62.5 | 84.9 | 153.8 | 121.9 | 56.6 | 197.4 | 224 | 192.5 |
| 2 | before 1 | 8.4 | 81.4 | 80.2 | 75.9 | 157.3 | 128.1 | 60.7 | 207.7 | 250 | 200.2 |
| 2 | after 1 | 8.7 | 109.6 | 100.5 | 100.4 | 210.0 | 194.7 | 86.3 | 308.1 | 256 | 251.2 |
| 2 | after 2 | 8.3 | 89.3 | 81.4 | 94.6 | 183.9 | 164.0 | 73.5 | 261.5 | 236 | 226.2 |
| 2 | before 2 | 3.9 | 84.7 | 83.1 | 74.8 | 159.5 | 130.3 | 62.8 | 213.7 | 212 | 201.9 |

Medians of check plus lowering:

| Set | Before | After | Baseline |
| --- | ---: | ---: | ---: |
| Round 1 (3 pairs) | 191.8 | 178.3 | 176.8 |
| Round 2 (2 pairs) | 158.4 | 197.0 | 176.8 |
| All trials | 159.5 | 183.9 | 176.8 |

The after times do not meet the bar: the median after check plus lowering is
above the baseline and above the paired before median.

- In round 1 the check is shorter in every pair, by 9.7 to 34.3 s, and the
  longest chain by 15 to 39 s. The chain no longer runs through the core
  lowering modules (`keptcatalog`, `piecestore`, `corepiece`,
  `taggedprofile`).
- Lowering is the same code before and after, but the after runs lower more
  modules on their busiest lane: a median of 236 against 216. Each lane lowers
  the modules it checked, so releasing readers before their component's
  records moves more of the program onto one lane, and lowering takes longer.
  Round 2's change to the scheduler did not even the lanes out (256 and 236).
- In round 2 the after runs also spent more summed semantic time (194.7 and
  164.0 s against 128.1 and 130.3 s), so their check was slower too. Semantic
  time is the checker's own work on each module and does not depend on the
  schedule, so this points at load during those builds. Two pairs cannot
  separate the two causes.

`nupp fixpoint` at `39878f215` reports that the core compiler emits itself
and its runtime outputs byte-identically (stage 3 compiler bundle
`597a1809cd795ddf7dfb584539e5f5d81ff40132916c8708f73c517aab6be1ad`).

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
