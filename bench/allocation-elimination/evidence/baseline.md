# Native allocation baseline

Use the native-core fixpoint at `e1c677c6a5287ecf963e5badcb0bd18d6516f4d7` as the control for [allocation elimination](../../../specs/todo/performance/nupp-allocation-elimination.md). Stage 2 reproduced the compiler image and runtime outputs from stage 1 byte for byte on arm64 macOS 26.6 (build `25G72`).

## Core artifacts

Build `./bin/nupp fixpoint --runtime core` from the pinned revision and use the files together from `build/core-fixpoint/stage2`. The recorded build used Apple Clang `21.0.0` (`clang-2100.4.1.1`) and the `aarch64-apple-darwin` core seed selected by `scripts/toolchain.pins`.

| Input | SHA-256 |
| --- | --- |
| macOS arm64 core seed archive | `0395791e7b834bb264fe60d79b15e592a6bd779bc1a36187a48b4f21ad250013` |
| `runtime` | `611d00ee5360b8505870548641ece8326d9e8a76ba4d51c7cc2472c0f8e6c0d2` |
| `compiler.bundle` | `bad9f6b63b696348652000385c7bdfe6fb5121a82028f5c5bcef7fcc886c4106` |
| `catalog-facts` | `dee58c673c72d2e4c73c241470bb7ae6390a35b35597119ae746b41ce1c6f609` |
| Ordered `lib/` file checksums | `74f2fb78ccb9fe2ae85184201441ede61a99b7ebf9b1670d1faa0fea6bf0742f` |

Use `shasum -a 256 runtime compiler.bundle catalog-facts` from the stage directory. For `lib/`, hash the sorted checksum list there.

```sh
LC_ALL=C find lib -type f -print | LC_ALL=C sort | xargs shasum -a 256 | shasum -a 256
```

The recorded build root was `/Volumes/bigbertha/workspaces/nupp-serial-memory-evidence/slabs-source`. Compiler bundles embed source paths, so a different checkout path can change the raw bundle checksum. Keep one verified stage-2 package as the common runtime for a comparison and record its raw hashes. The catalog facts include runtime-specific diagnostic IDs and must travel with their runtime and libraries.

## Workload inputs

The pinned Git tree is `f4844bbecfd46240939cb42962c281f3a689cf6a`. The cold self-build reads a fresh `git archive --format=tar` of the full revision and emits the 625-module compiler. Take the benchmark files and their dependencies from that same archive, even when running a candidate compiler.

| Workload input | SHA-256 |
| --- | --- |
| Full `git archive --format=tar` | `a2c7ae467e1e9ef68386efef6d7f852190ff1e111fc4d4a9af47c2db480354a7` |
| `git archive --format=tar REV src nupp.lua scripts/toolchain.pins scripts/bootstrap-seeds.json` | `be6849e6927dbd51c6aac4c447d5531a776ebc89ead08e602b5c66310bf8f6cf` |
| `bench/vm/compilercheck.bench.nupp` | `ba627a101d9bbb3598859ff1c127cf6dc986046ec4c379ad9efedf98886e2a22` |
| `bench/vm/workloads.bench.nupp` | `89f2b2ba21a62d044d5c98c68cd40970fc9a35ffdec54e8f197224a138ee9495` |
| `tests/core/catalog-compiler-front.nupp` | `ca2203389a06bc83cca38a9e6fcc3e6b9d373ca194ac582fa605a8a439d1885d` |
| `tests/core/catalog-tasks-basic.nupp` | `a963274457350ea59e386fa79682afa2e8e7216d52b68f0728b7b28359ceb5ff` |

Use `BENCH_CHECK_REVISION` set to the pinned revision for the cold and warm compiler checks. That harness uses `NUPP_CHECK_JOBS=1`, requires a successful cold check with compiled modules, and requires zero recompiled modules on the subsequent warm check. Use `BENCH_SCALE=1` for the six VM workloads and keep their source-defined checksums. The pinned stage-2 package built and ran the compiler front-end fixture, which returned its expected score of 15. The task fixture exercises cooperative checkpoints.

## Paired settings

Run the control image and candidate image on the same arm64 host, with the same `runtime`, `catalog-facts`, and packaged libraries. Give the candidate image access to the pinned `lib/` beside it. For a cold self-build, give each invocation fresh copies of the workload tree and a fresh output directory. Use one build worker, the native catalog path, bundle validation, and the disabled piece store. Run timing and RSS with ordinary collection and diagnostics disabled.

With `core` set to the absolute stage-2 package directory, use the same function for both images. Its other arguments are an absolute workload directory, image path, and output path.

```sh
build_compiler() (
    cd "$1" || exit
    env -u GC_STATS -u NUPP_ALLOCATION_STATS -u NUPP_GUEST_MEMORY \
        -u NUPP_CORE_DISCOVERY_PROBE \
        NUPP_COMPILER_ROOT="$PWD" NUPP_CORE_RUNTIME="$core/runtime" \
        NUPP_CORE_RUNTIME_FACTS="$core/catalog-facts" NUPP_CORE_COMPILER="$2" \
        NUPP_CORE_BUILD_JOBS=1 NUPP_CORE_CATALOG=1 NUPP_GUEST_PIECE_STORE=0 \
        NUPP_GUEST_VALIDATE=1 \
        "$core/runtime" "$2" /dev/null /dev/null __core-compiler "$3"
)
```

Record allocation instrumentation in a separate run with the same source and core artifacts. Keep the timing and RSS run free of the forced collections used for a heap census.
