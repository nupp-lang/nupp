# Frame storage for an eight-channel PCM meter

[The benchmark](../frame-channels.nupp) decodes PCM16 and accumulates weighted
energy over two channels selected for each frame. The input covers 128 blocks
of 4,096 frames and independently gives checksum `702473254`.

The selected dense array has eight entries. Its verified block initializes
all slots and uses the array only for indexed reads. The last read clears the
private range. The tagged frame grows from 33 to 41 slots and exposes no heap
identity for the array.

## Runtime measurements

On arm64 macOS, sixteen alternating uninstrumented process pairs had median
wall times of 1,037.8 and 904.5 ms. The paired median candidate/baseline
ratio was 0.8766, with a 95% bootstrap interval of 0.8689–0.8943. Median
peak RSS fell from 12,713,984 to 12,042,240 bytes. The paired RSS ratio was
0.9471, with a 95% interval of 0.9459–0.9478.

On AArch64 AOT, sixteen alternating uninstrumented pairs went from 1,817.8
to 1,564.0 ms median wall time. The paired median ratio was 0.8589, with
a 95% interval of 0.8533–0.8600. Median peak RSS went from 13,180,928 to
12,517,376 bytes. The paired RSS ratio was 0.9491, with a 95% interval of
0.9490–0.9502.

Separate catalog instrumentation counted zero candidate allocations at the
construction site. The baseline executed 524,288 allocations there,
requesting 75,497,472 bytes and consuming 83,886,080 rounded bytes.
Across the process, the allocation count went from 552,813 to 28,525,
minor collections went from 293 to 6, and visited roots went from
1,247,534 to 25,488. Peak external payload stayed at 411,488 bytes.
The allocation counters recorded zero outside or dropped sites. AOT removed
the same site and produced the same allocation and minor collection counts.
Each emitted bundle shrank by 24 bytes.

The catalog artifacts for fib, loops, tables, strings, records, and
closures were byte-identical with the pass enabled and disabled. Both
settings used the same runtime. The benchmark's two artifacts produced
the same result bytes.

The differential boundary case supports integral float keys and returns
nil for absent or inappropriate keys. Its restored coroutine produced the
same result across normal, collect-at-every-allocation, and interleaved
runs on the catalog and AArch64 AOT executors. The snapshot showed the runtime-built string in only the private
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
with frame storage disabled and enabled, respectively. The pinned fixpoint's
second stage produced the same meter instruction bytes and removed the same
allocations with the feature flag unset. The corresponding AOT artifacts have SHA-256 values
`7884d62219ba71231091c47356180d6cc0c6c99ddf9d6411708c23f08f5006a0`
and `201dee78de126bb2569bf06c94a733313daccd203a2df0a2dd2ec21bcf1507f1`.

## Cold compilation

One one-worker pair compiled clean archives of `b2b6397a2` with the
same compiler bundle, fresh caches, and zero reused module pieces.
Checking and lowering took 694 seconds with frame storage disabled and
703 seconds with it enabled, a 1.30% increase. Peak RSS went from
4,067,655,680 to 4,076,404,736 bytes, a 0.22% increase. Retired instructions
increased by 0.10%. Both modes produced compiler bundle SHA-256
`3b3b4b909e83ead48bc45e2a3c2637ebac773e28d1ea3bc5634e6d0142c169c3`.

End-to-end wall time, including OpenSSL provisioning in each fresh toolchain
cache, went from 1,007.19 to 1,032.43 seconds, a 2.51% increase. The
end-to-end measurement exceeded the 2% adoption bound.

The repeat used the final stage-2 compiler, independent empty piece stores
and the same provisioned toolchain. One worker ran per arm. The enabled
arm started first and both arms shared the same host load. Wall time went
from 727.26 to 727.43 seconds, a 0.023% increase. Both arms spent 378 seconds
checking and 315 seconds lowering. Peak RSS went from 4,283,105,280 to
4,283,072,512 bytes. All 11,603 function instruction streams and frame
sizes were identical. Raw bundle differences were limited to source path
digits from the two archive directories.

## Reproduce the comparison

Use a paired compiler and runtime carrying the matching dispatch facts.
Older installed pairs continue to lower this array to the heap. In a
paired self-build the compiler already knows which dispatch it will emit.
The first-stage compiler from the pinned seed selected heap storage with
the feature flag unset. It kept all 524,288 construction allocations and
produced the same checksum. Its executor also cleanly rejected the newer
artifact carrying the frame-read opcode. The pinned fixpoint rebuilt stage
2 and all its runtime outputs byte for byte in stage 3. The compiler bundle
has SHA-256 `3e10dec3dcf44d544245e4c8c0ea2637122d13224452176d20a2a875b1cff13e`.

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

Set `NUPP_CORE_CATALOG=0` for AArch64 AOT. Run the emitted artifacts in
separate, alternating processes with instrumentation disabled for timing and
peak RSS. Compile from an empty piece store when measuring cold compiler time.
