# Region-backed records probe

This probe uses the VM records workload's 200,000 two-field points and 20
read passes. The control keeps collected records. The packed and region
variants use the same columnar owners and field-access loop. The region adds
one byte arena and closes it after the owning array's scope. Each path returned
800,000 at scale 1 and 199,997 at scale 2.

Two native Core rounds used fresh guest processes and timed the work inside
the script. The second round reversed the order of the two candidates.

| Round | Collected records | Packed with the default allocator | Packed in a byte arena |
| --- | ---: | ---: | ---: |
| 1 | 503.934 ms | 1597.790 ms | 1586.681 ms |
| 2 | 472.220 ms | 1579.732 ms | 1643.884 ms |

Both typed-storage paths took over three times the control's elapsed time.
The region was slower than the equivalent packed control in the second
round. Stop at this early gate. A dedicated region path will need checked
access without the current per-element span overhead.

This experiment used the integrated macOS arm64 Core package built for
`531b0482cac9e5aada88b1e288e1206e88338c0d`. Run a fresh process for each
combination of `BENCH_SCALE=1|2` and
`NUPP_REGION_MODE=objects|packed|region`.

```sh
NUPP_CORE_AUTO_REBUILD=0 NUPP_CHECK_JOBS=1 NUPP_REGION_MODE=region BENCH_SCALE=1 \
  ./bin/nupp run bench/allocation-elimination/region-records-probe.nupp
```

The existing byte arena reclaims unmanaged backing. The probe leaves the
ownership proof, managed tracing, and task boundary behavior open.
