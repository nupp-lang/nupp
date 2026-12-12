# Per-package CPU time

The [cheap-to-change](../../../specs/done/testing/cheap-to-change.md) budget
is 60 CPU-seconds per test package. This file tests it with ordinary suite
runs and records each package's CPU and wall time separately.

## How it was measured

- **Revision.** `c6b8fbc7a`, the head of this task's branch.
- **Machine.** Apple M5 Pro, 18 cores, 48 GiB, macOS 26.7.3 (arm64),
  Apple clang 21.0.0. The run started only once the 1-minute load was under
  1.8, a tenth of the cores.
- **Run.** [`measure.py`](measure.py) runs each package as one ordinary
  `./bin/nupp test --scope=all --fresh --jobs=6 SUITE...` call with a warm
  compiler. A package is a directory under `tests/` and the suites directly in
  it. CPU time is user plus system time of that call and every process it
  started. Wall time is the call's own.
- **Cache mode.** `--fresh`: no result is reused.
- **Raw data.** [`packages.json`](packages.json).

## Result

| | Packages | CPU-seconds | Wall seconds |
| --- | ---: | ---: | ---: |
| All | 154 | 16,997 | 9,349 |
| At most 60 CPU-seconds | 94 | | |
| Over 60 CPU-seconds | 60 | | |

Every package passed. The smallest took 1.1 CPU-seconds, so one call's own
start-up adds about a second to each package.

60 of 154 packages are over the budget. The ones over it, most first:

| Package | Suites | CPU-seconds | Wall seconds |
| --- | ---: | ---: | ---: |
| `tests` | 74 | 2125 | 518 |
| `tests/compiler/pe` | 23 | 2070 | 507 |
| `tests/tools/packaging/bundle/delivery` | 1 | 1621 | 356 |
| `tests/tools/packaging` | 7 | 868 | 259 |
| `tests/tools/bench` | 1 | 576 | 100 |
| `tests/compiler/check` | 24 | 510 | 174 |
| `tests/compiler/interop` | 8 | 407 | 72 |
| `tests/stdlib/io/net` | 4 | 379 | 83 |
| `tests/compiler/project` | 12 | 365 | 202 |
| `tests/stdlib/serde/xml` | 11 | 311 | 80 |
| `tests/tools/lsp` | 4 | 293 | 320 |
| `tests/tools/repository` | 7 | 262 | 104 |
| `tests/compiler/types/oracle` | 1 | 261 | 66 |
| `tests/tools/packaging/bundle/scheduler` | 1 | 213 | 128 |
| `tests/tools/docs` | 9 | 209 | 204 |
| `tests/tools/packaging/bundle/threads` | 1 | 202 | 114 |
| `tests/tools/toolchain` | 3 | 201 | 57 |
| `tests/tools/test` | 8 | 189 | 254 |
| `tests/integration/simd` | 3 | 185 | 50 |
| `tests/stdlib/bytes` | 12 | 171 | 66 |
| `tests/compiler/syntax` | 6 | 140 | 74 |
| `tests/tools/bench/process/replication` | 1 | 140 | 161 |
| `tests/integration/coroutine` | 1 | 135 | 28 |
| `tests/compiler/check/ownership` | 4 | 134 | 104 |
| `tests/integration/stdlib` | 2 | 127 | 143 |
| `tests/compiler/lua` | 5 | 126 | 90 |
| `tests/stdlib/debug` | 3 | 122 | 128 |
| `tests/stdlib/serde/json` | 4 | 120 | 91 |
| `tests/stdlib/io/gpu` | 2 | 116 | 36 |
| `tests/stdlib/serde/contract/documents` | 1 | 112 | 120 |
| `tests/stdlib/io` | 6 | 104 | 60 |
| `tests/compiler/types` | 9 | 102 | 65 |
| `tests/tools/cli` | 3 | 100 | 70 |
| `tests/stdlib/coroutine` | 5 | 94 | 60 |
| `tests/stdlib/serde/contract/bindings` | 1 | 92 | 99 |
| `tests/compiler/project/contracts/check` | 1 | 91 | 105 |
| `tests/tools/packaging/bundle/forking` | 1 | 90 | 105 |
| `tests/compiler/comptime` | 8 | 90 | 71 |
| `tests/compiler/project/contracts/clink` | 1 | 88 | 47 |
| `tests/stdlib/serde` | 2 | 88 | 100 |
| `tests/compiler/check/effects` | 7 | 86 | 36 |
| `tests/integration/runtime` | 7 | 85 | 60 |
| `tests/tools/packaging/bundle/scope` | 1 | 84 | 96 |
| `tests/tools/packaging/bundle/channels` | 1 | 82 | 96 |
| `tests/stdlib/io/process` | 4 | 81 | 48 |
| `tests/tools/packaging/bundle/dedicated` | 1 | 81 | 95 |
| `tests/compiler/lua/budget` | 1 | 80 | 63 |
| `tests/stdlib/serde/contract/protocol` | 1 | 79 | 87 |
| `tests/compiler/project/contracts/compilation` | 1 | 78 | 94 |
| `tests/stdlib/io/cli` | 2 | 76 | 59 |
| `tests/integration/reload` | 2 | 75 | 72 |
| `tests/tools/packaging/bundle/lifetime` | 1 | 75 | 87 |
| `tests/nupp/compiler/s0` | 6 | 71 | 26 |
| `tests/compiler/check/associated` | 10 | 70 | 20 |
| `tests/integration/compiler/evals/catalog` | 1 | 69 | 103 |
| `tests/compiler/comptime/derive/acceptance/manifest` | 1 | 64 | 72 |
| `tests/stdlib/serde/yaml` | 3 | 63 | 40 |
| `tests/tools/packaging/bundle/providers` | 1 | 63 | 73 |
| `tests/tools/packaging/bundle/buffers` | 1 | 63 | 75 |
| `tests/integration/compiler` | 2 | 61 | 22 |

## What is left

- The top of the list is a few heavy packages: the `tests` root, the partial
  evaluator suites, the bundle delivery suite and packaging. Each needs its
  own split or speedup before it fits the budget.
- CPU above wall time means the package already runs in parallel. A package
  whose wall time is above its CPU time, such as `tests/tools/lsp`, spends
  that time waiting on processes or the clock.
