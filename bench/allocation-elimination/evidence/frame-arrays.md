# Frame storage for an eight-channel PCM meter

[The benchmark](../frame-channels.nupp) decodes PCM16 and accumulates weighted
energy over two channels selected for each frame. The input covers 128 blocks
of 4,096 frames and independently gives checksum `702473254`.

The selected dense array has eight entries. Its verified block initializes
all slots and uses the array only for indexed reads. The last read clears the
private range. The tagged frame grows from 33 to 41 slots and exposes no heap
identity for the array.

## Catalog measurements

On arm64 macOS, sixteen alternating uninstrumented process pairs had median
wall times of 1,037.8 and 904.5 ms. The paired median candidate/baseline
ratio was 0.8766, with a 95% bootstrap interval of 0.8689–0.8943. Median
peak RSS fell from 12,713,984 to 12,042,240 bytes. The paired RSS ratio was
0.9471, with a 95% interval of 0.9459–0.9478.

Separate instrumentation counted zero candidate allocations at the
construction site. The baseline executed 524,288 allocations there,
requesting 75,497,472 bytes and consuming 83,886,080 rounded bytes.
Across the process, the allocation count went from 552,813 to 28,525,
minor collections went from 293 to 6, and visited roots went from
1,247,534 to 25,488. Peak external payload stayed at 411,488 bytes.
The allocation counters recorded zero outside or dropped sites.

The catalog artifacts for fib, loops, tables, strings, records, and
closures were byte-identical with the pass enabled and disabled. Both
settings used the same runtime. The benchmark's two artifacts produced
the same result bytes.

The differential boundary case supports integral float keys and returns
nil for absent or inappropriate keys. Its restored coroutine produced the
same result across normal, collect-at-every-allocation, and interleaved
runs. The snapshot showed the runtime-built string in only the private
array's second tagged slot. The restored coroutine read it after the
original closed and a full collection ran. The loader refused invalid
bounds, a window overlap, and an invalid clear flag.

The measured unformatted fixture has SHA-256
`317c26468c1956498c2d2b6defc880ccbe7ce43512bcc7f1b3ae3a0fb3e78a1e`.
The tracked fixture changes whitespace only. Its SHA-256 is
`caaace65d9d47c7bf4fb1637e21632421bf091e009b0711b79b76d973cc7da78`.
The measured compiler bundle has SHA-256
`22c7a89e702ec71bf20f8fee021cc83295f86102846280d3fdb43acf15c42451`,
and the generated C runtime has SHA-256
`b628de85e5a608f723b6508b06fdefc84189203700041a662caf251a1f1e6562`.
The two catalog artifacts have SHA-256 values
`9b4d30f4016bef28355f02674586e76c37f770d38acad8bdd83147809fbc588e`
and `8e4a747437795eda649d0acb7c1cb0e67fbd147b3bc6ca5e1fb9b16daa4f2498`
with frame storage disabled and enabled, respectively.

## Reproduce the comparison

Use a paired compiler and runtime carrying the matching dispatch facts.
Older installed pairs continue to lower this array to the heap. In a
paired self-build the compiler already knows which dispatch it will emit.
The pinned seed's first-stage runtime can run the heap artifact and
rejects a newer artifact carrying the frame-read opcode with a transport
error.

```sh
package=$(./scripts/core-cli current)
artifacts=$(mktemp -d)
for mode in 0 1; do
  NUPP_CORE_CATALOG=1 NUPP_GUEST_PIECE_STORE=0 \
    NUPP_CORE_RUNTIME_FACTS="$package/catalog-facts" \
    NUPP_CORE_BUILD_JOBS=1 NUPP_FRAME_ARRAYS="$mode" \
    NUPP_RECORD_FIXTURE=bench/allocation-elimination/frame-channels \
    NUPP_RECORD_OUTPUT="$artifacts/channels-$mode.bundle" \
    ./bin/nupp run bench/allocation-elimination/emit-record-benchmark.lua
  NUPP_ALLOCATION_SITES=1 "$package/runtime" "$artifacts/channels-$mode.bundle" \
    /dev/null "$artifacts/result-$mode.bin" 2>"$artifacts/sites-$mode.log"
done
cmp "$artifacts/result-0.bin" "$artifacts/result-1.bin"
```

Run the emitted artifacts in separate, alternating processes with
instrumentation disabled for timing and peak RSS. Compile from an empty
piece store when measuring cold compiler time.
