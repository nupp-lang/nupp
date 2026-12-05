# Allocation policies for growable stream buffers

A 512 KiB byte arena served a full sixteen-batch workload with one backing allocation. It retained 75% less backing between batches than reusing one default buffer per stream. The arena took longer than both default policies on the measured native Core target.

## Workload and results

[The approved consumer experiment](https://github.com/nupp-lang/nupp/pull/187) rotates a large stream across sixteen lanes. Each of sixteen batches interleaves 512-byte writes to sixteen `bytes.Buffer` instances. One buffer receives 128 KiB and the other fifteen receive 512 bytes. Every buffer stays live until the end of its batch. All three policies check the same bytes from `tests/fixtures/compression-codec/input.bin`. The check uses reads smaller than a quarter of each result so it cannot cause the default buffer to share its backing and detach on a later write.

Fresh starts a default buffer per stream per batch. Reuse keeps one default buffer per stream and resets it. Arena starts fresh buffers with the same arena, closes each batch's buffers, and resets the arena. Its backing provider enforces the 512 KiB payload budget.

| Measure per sixteen-batch cycle | Fresh | Reuse | Arena |
| --- | ---: | ---: | ---: |
| Backing allocations | 384 | 144 | 1 |
| Buffer backing requests, including growth | 384 | 144 | 384 |
| Most backing bytes retained at a completed batch | 138,752 | 2,097,152 | 524,288 |
| Most backing bytes retained between batches | 0 | 2,097,152 | 524,288 |
| Peak external backing charge on the guest heap, bytes | 941,280 | 2,897,728 | 661,008 |
| Guest table allocations | 17,620 | 17,365 | 14,318 |
| Guest Core view allocations | 4,336 | 4,336 | 6,000 |
| Median elapsed time, ms | 31.81 | 33.14 | 42.91 |

The default allocation count includes the first write into each buffer and each observed capacity change. Core allocates a new backing block on those transitions. The arena count comes from its backing provider. Arena buffer requests include page suballocations. The retained-byte rows count buffer capacity or arena page payload at batch boundaries. The peak external charge includes the whole guest's tracked backing, including transient capacity and the startup charge. These are capacity measures.

Guest wrapper counts subtract a zero-cycle run of the same program. The table and Core view rows include all guest allocations of those kinds during the workload. Record allocations were zero for all three policies. The arena made 20,318 table, record, and view allocations together, 7.5% fewer than fresh buffers and 6.4% fewer than reuse.

Timing used six paired groups on an Apple M5 Pro running macOS arm64. Each policy ran eight complete cycles in a fresh process per group, with one group for each of the six policy orders. The timer covers buffer creation, writes, byte checks and cleanup. It starts after input preparation and excludes compiler and process startup time. Counters and observation were off for timing. The median paired arena time ratio was 1.37× fresh and 1.30× reuse. The 95% paired bootstrap intervals were 1.23–1.40× and 1.26–1.34×, respectively. The practical margin was 5%.

## Reproduce the measurement

The benchmark guest was lowered from the allocator implementation at `fe6d9b54e5b6205854ac7ff8de73555130f8a4e9` using the verified #191 macOS Core package built at `d543955157945f51427bdd7cd4618a093daa6cf6`. Those source trees differ only in a spec Markdown file. All counts and timings used that same guest and runtime.

| Core package file | SHA-256 |
| --- | --- |
| `compiler.bundle` | `8c74abc05244c9853ae4586cbe7d29fe0c148e21b43de6ab80ee5e7d3bb7a424` |
| `runtime` | `44ee197a2b667c9ee14282b0de26a5f2d1800d06302024816af326b928f89d8c` |
| `catalog-facts` | `c7bff6cf50327163af82b03529b64008cec50a316e47602d6bb832ee955e3052` |

Set `core` to an existing native Core package with allocation metrics and `toolchain` to the pinned toolchain cache. Use the following commands from the repository root to restore the measured source and build the benchmark guest once.

```sh
repo=$(pwd)
input=$(mktemp -d)
out=$(mktemp -d)
git archive fe6d9b54e5b6205854ac7ff8de73555130f8a4e9 | tar -x -C "$input"
mkdir -p "$input/bench/allocator"
cp "$repo/bench/allocator/streams.nupp" "$input/bench/allocator/"
cd "$input" || exit

env NUPP_COMPILER_ROOT="$PWD" NUPP_CORE_RUNTIME="$core/runtime" \
    NUPP_CORE_COMPILER="$core/compiler.bundle" NUPP_CORE_CATALOG=1 \
    NUPP_CORE_RUNTIME_FACTS="$core/catalog-facts" NUPP_CORE_BUILD_JOBS=1 \
    NUPP_NATIVE_JOBS=1 NUPP_TOOLCHAIN_DIR="$toolchain" \
    "$core/runtime" "$core/compiler.bundle" /dev/null /dev/null \
    __core-compiler "$out" bench/allocator/streams.nupp
```

Run one observed cycle per policy and one zero-cycle guest for startup. Subtract startup only from the object allocation counts `obj02cnt`, `obj03cnt` and `obj14cnt`. Use `extpeak` directly.

```sh
env -u GC_STATS NUPP_ALLOCATION_STATS=1 \
    "$core/runtime" "$out/streams.bundle" /dev/null /dev/null fresh 0 observe \
    > "$out/startup.txt" 2> "$out/startup.gc"
for policy in fresh reuse arena; do
    env -u GC_STATS NUPP_ALLOCATION_STATS=1 \
        "$core/runtime" "$out/streams.bundle" /dev/null /dev/null "$policy" 1 observe \
        > "$out/$policy.txt" 2> "$out/$policy.gc"
done
```

Run the six paired timing groups separately. Divide each reported `elapsed_ms` by eight for the per-cycle sample.

```sh
for order in 'fresh reuse arena' 'fresh arena reuse' 'reuse fresh arena' \
    'reuse arena fresh' 'arena fresh reuse' 'arena reuse fresh'; do
    for policy in $order; do
        printf '%s ' "$policy"
        env -u GC_STATS -u NUPP_ALLOCATION_STATS -u NUPP_GUEST_MEMORY \
            "$core/runtime" "$out/streams.bundle" /dev/null /dev/null "$policy" 8
    done
done
```
