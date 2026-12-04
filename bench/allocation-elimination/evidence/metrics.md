# Native allocation metrics

The one-worker cold compiler self-build uses the same image, workload archive, and settings as the [pinned baseline](baseline.md). The diagnostic run adds allocation counters to the native runtime. A separate run with the pinned runtime measures peak resident set size.

## Uninstrumented run

The build compiled all 625 modules and reused zero pieces. It completed in 764.96 seconds on the pinned macOS arm64 host.

| Memory measure | Bytes | GiB |
| --- | ---: | ---: |
| Peak RSS | 4,260,904,960 | 3.97 |
| Peak physical footprint | 4,621,045,720 | 4.30 |

## Allocation diagnostics

The diagnostic native runtime built all 625 modules in 781.17 seconds. Tables accounted for 80.6% of allocations and 82.3% of rounded allocation bytes. The collector counters below describe the compiler heap. Local validation ran alongside this capture, so elapsed collector time includes scheduling on that host.

| Kind | Allocations | Requested bytes | Rounded bytes | Retired objects | Recycled bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| String | 45,968,142 | 7,001,795,255 | 7,577,319,104 | 45,296,240 | 7,484,653,344 |
| Table | 351,384,294 | 45,051,691,136 | 45,126,192,640 | 339,327,612 | 43,579,608,064 |
| Record | 0 | 0 | 0 | 0 | 0 |
| VM storage | 0 | 0 | 0 | 0 | 0 |
| Closure | 12,624,339 | 889,587,152 | 939,533,856 | 12,314,545 | 917,194,368 |
| Cell | 24,145,909 | 965,836,360 | 1,159,003,632 | 23,883,464 | 1,146,406,272 |
| Bytes | 0 | 0 | 0 | 0 | 0 |
| Iterator | 0 | 0 | 0 | 0 | 0 |
| String slice | 0 | 0 | 0 | 0 | 0 |
| Userdata | 27,557 | 1,322,736 | 1,322,736 | 27,544 | 1,322,112 |
| Thread | 0 | 0 | 0 | 0 | 0 |
| Boxed integer | 49,185 | 1,573,920 | 1,573,920 | 49,164 | 1,573,248 |
| Core storage | 1,618,315 | 51,786,080 | 51,786,080 | 1,618,272 | 51,784,704 |
| Core view | 175 | 14,000 | 14,000 | 175 | 14,000 |
| **Total** | **435,817,916** | **53,963,606,639** | **54,856,745,968** | **422,517,016** | **53,182,556,112** |

| Backing and collection counters | Value |
| --- | ---: |
| External capacity growth, bytes | 34,175,096,520 |
| External capacity released, bytes | 32,611,148,800 |
| External capacity live at close, bytes | 1,563,947,720 |
| Peak external capacity charge, bytes | 1,569,415,504 |
| Large mappings unmapped, bytes | 0 |
| Root visits | 3,996,385 |
| Child visits | 815,004,272 |
| Full cycles | 13 |
| Minor cycles | 482 |
| Elapsed collector time, seconds | 27.70 |

## Scope

`NUPP_ALLOCATION_STATS=1` emits one diagnostic block to standard error per native guest heap at close, before the final teardown collection. Each line has the form `gc NAME VALUE`. The benchmark leaves normal garbage collection enabled in both runs and uses the same compiler image from the pin.

Object counters cover successful heap-slot allocations. The requested bytes include the inline payload and object header. Rounded bytes use the size-class slot, or the full page-rounded mapping with its prefix for large objects. The sums count repeated use of the same slot each time it is allocated. Retirement counts objects the collector declares dead. Recycled bytes count slots and mappings returned by the allocator, excluding quarantined slots. `larfre` is the portion returned directly to the OS as large mappings. Reusable small slots can stay mapped.

External capacity follows the collector's backing accounting. `extgrow` and `extfree` sum increases and decreases in charged capacity, and `extlive` and `extpeak` report the current and peak charge. The charge is a logical accounting value. Shared backing, reserved slab pages, and OS residency can differ from charged capacity.

Root visits count the collector's visits to root words, including scalar candidates. Child visits count value slots scanned by the strong, ephemeron, and remembered-card marking paths. They include repeat visits during rescans. `gcnanos` sums monotonic elapsed time in full-cycle root starts, marking and sweeping increments, and minor collections. It excludes released-backing drains outside the collector, guest finalizer execution, oracle runs, and the final teardown collection.

Object and backing totals exclude frame stacks, uncharged allocator metadata and backing, intern indexes, compiler and JIT metadata outside the guest heap, host memory, and diagnostic state. The timing and RSS run keeps the allocation flag, `GC_STATS`, and forced collection diagnostics off. macOS `/usr/bin/time -l` reports the runtime process's maximum resident set size.

A smoke run allocated tables and long strings, collected while the tables were reachable, then collected after dropping them. Both flag settings produced the same output. Only the enabled run emitted allocation counters. The kind rows summed to the heap's allocation and retirement totals, and the external capacity balance matched the live charge.

## Reproduce the runs

The diagnostic code is at `fabf896f1492de041c5224cd6b18c8b4ecbea1a7`. Create `"$diag/c"` and emit the diagnostic runtime with `./bin/nupp __core-c "$diag/c"` from that revision, with `NUPP_CORE_RUNTIME_FACTS="$diag/catalog-facts"`. Build it with `NUPP_CORE_BRIDGE_DIR="$diag" ./scripts/core-bridge --c-runtime="$diag/c"`. The hashes identify the recorded diagnostic artifacts.

| Artifact | SHA-256 |
| --- | --- |
| Diagnostic `nupp-core` | `659f835d9e94bc2d4206b4a53d133c36df63b24bf27e299c16e8497c46007f76` |
| Diagnostic `catalog-facts` | `c7bff6cf50327163af82b03529b64008cec50a316e47602d6bb832ee955e3052` |
| Compiler bundle produced by the RSS run | `d6248d9ed478b38076afb85ad19b29c69861e49a310c3d9b107e1d1987ef73ba` |
| Compiler bundle produced by the diagnostic run | `fa0fe3feb3056a3cf4153833ff38f3a0f9184cc29a0e2e1a5c62a8b0e9661b2f` |

The output bundles carry their own input paths and runtime diagnostic tables. The diagnostic runtime has one additional raise site for allocating the counter storage. Both bundles produced identical command help with their paired runtimes.

For both runs, set `core` to the pinned package directory and expand the pinned archive into a fresh `input` directory outside the worktree used for tests. Some compiler fixtures index the whole worktree and would find duplicate providers in an archive kept there. Use the [baseline command](baseline.md#paired-settings) with `/usr/bin/time -l` before the runtime executable for RSS. For the diagnostic run, set `diag` to the diagnostic package directory and `output` to a new output path.

```sh
cd "$input" || exit
env -u GC_STATS -u NUPP_GUEST_MEMORY -u NUPP_CORE_DISCOVERY_PROBE \
    NUPP_ALLOCATION_STATS=1 NUPP_COMPILER_ROOT="$PWD" \
    NUPP_CORE_RUNTIME="$diag/nupp-core" NUPP_CORE_RUNTIME_FACTS="$diag/catalog-facts" \
    NUPP_CORE_COMPILER="$core/compiler.bundle" NUPP_CORE_BUILD_JOBS=1 \
    NUPP_CORE_CATALOG=1 NUPP_GUEST_PIECE_STORE=0 NUPP_GUEST_VALIDATE=1 \
    "$diag/nupp-core" "$core/compiler.bundle" /dev/null /dev/null __core-compiler "$output"
```
