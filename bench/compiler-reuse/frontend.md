# Cold check and lowering time

Measured on 2026-12-12 on the [baseline](baseline.md)'s host (Apple M5 Pro, 18
cores, 48 GiB, macOS 26.7.3) with four check, native and build workers. Every
build compiled the same sources, core-dev
[`499729b65`](https://github.com/nupp-lang/nupp/tree/499729b65), so a trial
differs only in the compiler that builds them. "Before" is the compiler built
from `499729b65`. "After" is the compiler built from `499729b65` with this
change.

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

Each pair ran back to back under the machine's lock for heavy Nupp work, with an
empty `NUPP_CACHE_HOME` and an empty `build/`. The builder sits at an
installed-generation path, so the piece store keys pieces as the launcher's
cold build does. Lowering is the cold catalog's describe, prepare and emit wall
time. Semantic, record and worker are summed over the four workers.

| Trial | Check wall s | Longest chain s | Lowering s | Check + lowering s | Semantic s | Record s | Worker s | Build wall s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| baseline (`44f2fd7ac`) | 90.5 | 89.0 | 86.3 | 176.8 | 142.7 | 69.4 | 237.4 | 238.3 |
| before 3 | 78.6 | 77.5 | 71.5 | 150.1 | 120.5 | 58.9 | 199.0 | 189.8 |
| after 3 | 68.9 | 62.5 | 84.9 | 153.8 | 121.9 | 56.6 | 197.4 | 192.5 |
| before 2 | 107.3 | 105.7 | 84.5 | 191.8 | 164.8 | 81.7 | 273.2 | 235.0 |
| after 2 | 89.6 | 81.4 | 102.5 | 192.2 | 164.3 | 77.9 | 267.6 | 236.0 |
| before 1 | 123.2 | 120.5 | 113.4 | 236.6 | 184.3 | 105.1 | 316.9 | 290.1 |
| after 1 | 88.9 | 81.3 | 89.4 | 178.3 | 164.5 | 73.6 | 265.5 | 224.6 |

During pairs 1 and 2 the load average was 12 to 20, and another worktree's
self-build was running outside the lock. Pair 3 ran at a load average of 5 to
8. The summed semantic
time tracks that load, and within each pair it is close.

- The check is shorter in every pair: by 9.7 s (12%) on the quiet pair, and by
  17.7 s and 34.3 s under load. Its longest chain is 15 to 39 s shorter. The
  chain no longer runs through the core lowering modules (`keptcatalog`,
  `piecestore`, `corepiece`, `taggedprofile`). It now runs through the C
  emitter (pairs 1 and 2) or the GPU lowering modules (pair 3).
- Lowering is the same code before and after, and it varies more between runs
  than the change saves: 71.5 to 113.4 s before, 84.9 to 102.5 s after. Each
  lane lowers the modules it checked, so the wall time follows how the
  schedule spread the modules between lanes. Check plus lowering is lower in
  pair 1 and within 4 s in pairs 2 and 3.
- On the quiet pair, the after check (68.9 s), lowering (84.9 s) and their sum
  (153.8 s) are each lower than the baseline's (90.5 s, 86.3 s and 176.8 s).

`nupp fixpoint` on this change reports that the core compiler emits itself and
its runtime outputs byte-identically (stage 3 compiler bundle
`edf90210d917374ad7e414797c93de35f0ffa8a14922ce1d84bc1d22dc4db737`).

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
