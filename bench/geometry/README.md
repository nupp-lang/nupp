# Native geometry allocation profile

[The transform workload](transformprofile.nupp) applies two binary64 point
transforms with nonuniform scale and different rotation axes. Both routes
check every result against the exact reference coordinates `(0, 4, -10)`.
The destination route reuses caller-owned vectors for the intermediate and
final points.

| Per composed point | Returned vectors | Reused destinations |
| --- | ---: | ---: |
| Managed geometry allocations | 10 | 8 |
| Struct storage allocations | 4 | 2 |
| Struct view allocations | 6 | 6 |
| Bytes requested by those allocations | 608 | 544 |

The [binary64 implementation](../../src/math/geometry/internal/transform64.nupp)
creates views for scale, rotation, and translation in each transform.
`transformDirectionInto` materializes one scaled vector each time. Returning
the point materializes an additional vector in each transform. Caller-owned
destinations save those two returned vectors.

The numbers are from macOS ARM64 with the native Core runtime, using
geometry sources at `135e8e1aae198dfbfb3218999aa13b616cadf2f4` and compiler
bundle SHA-256 `54b3689d260decacd2be951cae80be781365c08fcdf2878729b4ddfc917f46df`.
[Geometry correctness compiler](https://github.com/nupp-lang/nupp/pull/950#issuecomment-7880601005)

Subtracting each route's zero-repetition run removes setup. The 1,024-point
runs produced 4,096 and 2,048 storage allocations respectively, and 6,144
views each. Allocation sites attributed all of these to the four source
lines described above. Each measured run also materialized one diagnostic
string in the reference assertion.

## Reproduce the profile

From the repository root, set `core` to a native Core CLI package with
allocation sites and create a scratch directory for the guest.

```sh
out=$(mktemp -d)
NUPP_COMPILER_ROOT="$PWD" NUPP_CORE_RUNTIME="$core/runtime" \
    NUPP_CORE_COMPILER="$core/compiler.bundle" NUPP_CORE_CATALOG=1 \
    NUPP_CORE_RUNTIME_FACTS="$core/catalog-facts" NUPP_CORE_BUILD_JOBS=1 \
    NUPP_NATIVE_JOBS=1 "$core/runtime" "$core/compiler.bundle" /dev/null /dev/null \
    __core-compiler "$out" bench/geometry/transformprofile.nupp

for mode in returned destination; do
    for count in 0 1024; do
        NUPP_ALLOCATION_STATS=1 NUPP_ALLOCATION_SITES=1 \
            "$core/runtime" "$out/transformprofile.bundle" /dev/null /dev/null \
            "$mode" "$count" 2>"$out/$mode-$count.gc"
    done
done
```

Subtract the zero-repetition `obj13cnt` and `obj14cnt` counters and divide
by 1,024 for the per-point storage and view counts. The corresponding
`obj13req` and `obj14req` counters give the requested bytes. The
`allocsite` rows identify the source line and allocation kind.

## Scalar verification

`geometryapitest` and `geometrycontrolstest` passed all 11 cases uncached
on macOS ARM64 and Linux ARM64 against geometry sources at
`135e8e1aae198dfbfb3218999aa13b616cadf2f4`. The Linux run reused the Core
compiler from that commit's trunk run. Both suites also passed in the
Windows x64 merge group for the same source.
[Linux compiler](https://github.com/nupp-lang/nupp/actions/runs/50628122764/job/156221319888)
[Windows API suite](https://github.com/nupp-lang/nupp/actions/runs/50621318931/job/156206865344)
[Windows controls suite](https://github.com/nupp-lang/nupp/actions/runs/50621318931/job/156206865506)
