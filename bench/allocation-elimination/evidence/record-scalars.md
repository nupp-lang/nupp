# Scalar replacement in a stereo PCM meter

[The benchmark](../pcm-meter.nupp) decodes little-endian stereo PCM16,
accumulates left and right channel energy, and counts clipped samples. Its
deterministic input contains both rails and runs through 128 blocks of 4,096
frames. An independent calculation gives checksum `154318758`.

The temporary `Frame` holds the two decoded samples until the meter reads
them. It has one executed allocation per frame with scalar replacement
disabled. The optimized graph keeps the samples in scalar values.

## Measurements

On arm64 macOS, both the catalog interpreter and AArch64 AOT removed all
524,288 allocations at the `Frame` construction, totaling 67,108,864
requested and rounded bytes. The result files were byte-identical across
both settings and tiers. The allocation traces had zero outside or dropped
entries.

Each tier used sixteen alternating process pairs. The intervals are 95%
paired bootstrap intervals.

| Tier | Median wall, off → on | Paired time ratio | Median peak RSS, off → on |
| --- | ---: | ---: | ---: |
| Catalog interpreter | 306.3 → 215.8 ms | 0.703 (0.694–0.711) | 9.86 → 9.59 MiB |
| AArch64 AOT | 559.3 → 387.8 ms | 0.695 (0.683–0.707) | 10.31 → 10.05 MiB |

Across eighteen fresh catalog compilations per mode, the paired wall-time
ratio was 1.0025 (0.9868–1.0193). The process CPU-time ratio was 1.0041
(0.9964–1.0118). All runs used the same compiler and an empty piece store.
Cold compiler RSS varied across forks. Its median paired ratio was 1.000
with a 95% bootstrap interval of 0.967–1.021.

The `records` refusal control produced identical bundles with both settings
and the checksum `800000`. Both traces retained 200,000 `Point` allocations
and 25,600,000 requested and rounded bytes. The shared bundle SHA-256 is
`b3c13e213310e67a480b34b24618323a819aa1b4deffed7ff536f7dafc398fac`.

The measured source SHA-256 is
`4e67ac963e24f295029311fe94dfe0615d31423de862b80596be1370b4f68746`.
The catalog used the pinned compiler and runtime that stages 2 and 3
reproduced byte for byte. The compiler bundle SHA-256 is
`879d4e64efef4c6f773a919150a7d5702727eddf3cffc1a7226e16a219e46b3c`.
The catalog artifacts have SHA-256
`be437e4c614d278857d986efeb9fb4d68f8aa026e14c234d20f55a0240c095a0`
with scalar replacement off and
`1f19330bc0c1ae20f1bf44539d0d503a74eb63d893fd6727963ab472e7d6e8bf`
with it on.

The AArch64 artifacts were emitted by stage 1 at the same source revision.
Their SHA-256 values are
`603f75856535f54bb3eac3494d44ce5b9bc292146d2b0ebfd2ca785073badd78`
with scalar replacement off and
`c76fd22a1e9afc94f90466f6d45566f259ebdefbad85329c427ea23b3bd00c88`
with it on.

## Reproduce the comparison

Run from the checkout with the compiler and runtime from the same pinned
self-build. This emits the two catalog artifacts with the piece store
disabled. Use `NUPP_CORE_CATALOG=0` for AArch64 AOT.

```sh
package=$(./scripts/core-cli current)
artifacts=$(mktemp -d)
for mode in 0 1; do
  NUPP_CORE_CATALOG=1 NUPP_GUEST_PIECE_STORE=0 \
    NUPP_CORE_RUNTIME_FACTS="$package/catalog-facts" \
    NUPP_CORE_BUILD_JOBS=1 NUPP_RECORD_SCALARS="$mode" \
    NUPP_RECORD_OUTPUT="$artifacts/pcm-$mode.bundle" \
    ./bin/nupp run bench/allocation-elimination/emit-record-benchmark.lua
  NUPP_ALLOCATION_SITES=1 "$package/runtime" "$artifacts/pcm-$mode.bundle" \
    /dev/null "$artifacts/result-$mode.bin" 2>"$artifacts/sites-$mode.log"
done
cmp "$artifacts/result-0.bin" "$artifacts/result-1.bin"
```

Run the emitted artifacts in separate, uninstrumented processes for timing
and peak RSS, in alternating baseline and candidate order. Use the same
128-block input in every process. Measure compilation separately with fresh
compiler processes and the incremental piece store disabled. Both variants
use the same installed native toolchain.

The existing `records` control can use the same emitter with
`NUPP_RECORD_FIXTURE=tests/core/catalog-workload-records` and `BENCH_SCALE=1`.
Its published `Point` objects must still allocate.
