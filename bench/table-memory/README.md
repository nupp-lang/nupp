# Table movement and cloning

[The fixture](src/main.nupp) checks the returned table and sample values. It
prepares the source and destination before timing, warms up once, and reports
three steady samples. Each process runs one workload and one size.

```sh
cd bench/table-memory
../../bin/nupp build
NUPP_ALLOCATION_STATS=1 ./build/table-memory 64 16 move-right scalars
NUPP_ALLOCATION_STATS=1 ./build/table-memory 1024 12 move-distinct references
```

## Native core measurements

Apple M5 Pro, macOS 26.6, ARM64. Both runtimes executed the same guest bundle
(`601f300618c5c8048fa5d1dd1ffd6b6a083cc7508cd7501c38fc90493930d2c0`).
The baseline runtime was built from `b59d53c573852fe1ecc547fbf13e9f69ca1186d5`.
The candidate replaced the range-copy path with a bounded array move. The
clone and sparse-move cases exercise the existing loops as controls.

Times are medians in milliseconds per batch. The 64-element cases use 16
operations on scalar values. The 1,024-element cases use 12 operations on
shared references. Object allocations and backing growth are per process and
include the same setup, warmup, and three samples in each variant. Both
counters matched exactly for every pair.

| Workload | Elements | Before (ms) | After (ms) | Object allocations | Backing growth (bytes) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Move right, overlapping | 64 | 21.125 | 2.208 | 1,270 | 63,552 |
| Move right, overlapping | 1,024 | 276.667 | 8.167 | 1,271 | 71,264 |
| Move left, overlapping | 64 | 22.542 | 2.000 | 1,269 | 63,552 |
| Move left, overlapping | 1,024 | 244.792 | 8.375 | 1,270 | 71,264 |
| Move onto the same range | 64 | 23.000 | 1.458 | 1,270 | 63,552 |
| Move onto the same range | 1,024 | 238.000 | 1.333 | 1,271 | 71,264 |
| Move into a distinct table | 64 | 24.792 | 5.042 | 1,334 | 68,160 |
| Move into a distinct table | 1,024 | 246.667 | 10.750 | 1,319 | 82,528 |
| Move a range with a hole | 64 | 28.917 | 26.583 | 1,336 | 68,160 |
| Move a range with a hole | 1,024 | 266.541 | 251.125 | 1,321 | 82,528 |
| Clone dense | 64 | 24.041 | 23.917 | 1,339 | 96,320 |
| Clone dense | 1,024 | 243.458 | 246.916 | 1,324 | 464,480 |
| Clone hash | 64 | 119.458 | 127.625 | 1,340 | 448,880 |
| Clone hash | 1,024 | 1,488.542 | 1,366.125 | 1,325 | 4,869,776 |
| Clone mixed | 64 | 141.542 | 140.917 | 1,341 | 482,160 |
| Clone mixed | 1,024 | 1,577.916 | 1,687.250 | 1,326 | 5,271,184 |

A copied array slot holds eight bytes. The overlapping workloads therefore
transfer 8,064 or 98,208 bytes of entries per timed batch. Each copy into a
distinct table transfers 8,192 or 98,304 bytes per batch. The same-range case
skips the writes after checking the receiver and bounds. The runtime counters
report the amount of backing storage allocated during the process.

The [behavior tests](../../tests/compiler/lua/tableintrinsictest.lua) cover
holes, overlapping ranges, metatable reads and writes, and strong and weak
references across collection.
