# Table filling, movement, and reuse

[The fixture](src/main.nupp) checks the returned table and sample values. It
prepares the source and destination before timing, warms up once, and reports
three steady samples. Each process runs one workload and one size.

```sh
cd bench/table-memory
../../bin/nupp build
NUPP_ALLOCATION_STATS=1 ./build/table-memory 64 16 move-right scalars
NUPP_ALLOCATION_STATS=1 ./build/table-memory 1024 12 move-distinct references
```

## Move and clone on the native core

Apple M5 Pro, macOS 26.6, ARM64. Both runtimes executed the same guest bundle
(`601f300618c5c8048fa5d1dd1ffd6b6a083cc7508cd7501c38fc90493930d2c0`).
The baseline runtime was built from `b59d53c573852fe1ecc547fbf13e9f69ca1186d5`.
The candidate replaced the range-copy path with a bounded array move. The
clone and sparse-move cases exercise the existing loops as controls.

Times are medians in microseconds per batch. The 64-element cases use 16
operations on scalar values. The 1,024-element cases use 12 operations on
shared references. Object allocations and backing growth are per process and
include the same setup, warmup, and three samples in each variant. Both
counters matched exactly for every pair.

| Workload | Elements | Before (µs) | After (µs) | Object allocations | Backing growth (bytes) |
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
transferred 8,064 or 98,208 bytes before and skips the writes after checking
the receiver and bounds. A move through one hole still covers the full copy
range. These are entry bytes, including the nil slot that clears the hole in
the destination.

Both clone variants copy the same payload. Dense clones copy one eight-byte
value per slot. Hash clones copy a key and value per entry, and mixed clones
copy both regions. Per timed batch, the dense, hash, and mixed payloads are
8,192, 16,384, and 24,576 bytes at 64 elements and 98,304, 196,608, and
294,912 bytes at 1,024 elements. The payload excludes internal rehashing and
backing growth.

The [behavior tests](../../tests/compiler/lua/tableintrinsictest.nupp) cover
holes, overlapping ranges, metatable reads and writes, and strong and weak
references across collection.

## Fill, clear, and reserve on the native core

The following batches run on Apple M5 Pro, macOS 26.6, ARM64, at source
`994bf42ef2c32aa55e6d524b3b29bc0368cd455f`. Both variants use the same runtime
and guest bundle (`466cf7940fe6bbb5d328784af14d1c953742e1d228212d3d9df83168ce91147a`).
The 64-element batches run 16 operations and the 1,024-element batches run
12. Each process warms up once and reports three samples. The table gives
elapsed medians in milliseconds per batch.

The loop writes each key individually. The builtin calls `table.fill` for
fill and range clear. The clear/refill workload varies the clearing step and
uses the same refill loop in both variants. Construction uses the same loop
for both variants, with `table.reserve` before the loop in the builtin case.
The fixture verifies the resulting values outside the timer.

```sh
cd bench/table-memory
NUPP_RUNTIME=core ../../bin/nupp build --host native
NUPP_ALLOCATION_STATS=1 ./build/table-memory 64 16 fill scalars loop
NUPP_ALLOCATION_STATS=1 ./build/table-memory 64 16 fill scalars builtin
./build/table-memory 64 16 construct scalars loop copies
```

| Workload | Elements | Values | Loop (ms) | Builtin (ms) | Object allocations / backing growth (bytes), each variant | Growth copies (bytes), loop / builtin |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| Fill | 64 | scalars | 0.0255 | 0.0103 | 1,286 / 63,584 | 0 / 0 |
| Fill | 64 | references | 0.0294 | 0.0105 | 1,287 / 63,616 | 0 / 0 |
| Fill | 1,024 | scalars | 0.2614 | 0.0883 | 1,286 / 71,264 | 0 / 0 |
| Fill | 1,024 | references | 0.2813 | 0.1040 | 1,287 / 71,296 | 0 / 0 |
| Clear range | 64 | scalars | 0.0247 | 0.0108 | 1,302 / 71,392 | 0 / 0 |
| Clear range | 64 | references | 0.0253 | 0.0089 | 1,303 / 71,424 | 0 / 0 |
| Clear range | 1,024 | scalars | 0.2836 | 0.0905 | 1,298 / 161,504 | 0 / 0 |
| Clear range | 1,024 | references | 0.2845 | 0.0871 | 1,299 / 161,536 | 0 / 0 |
| Clear and refill | 64 | scalars | 0.0544 | 0.0393 | 1,286 / 63,584 | 0 / 0 |
| Clear and refill | 64 | references | 0.0538 | 0.0394 | 1,287 / 63,616 | 0 / 0 |
| Clear and refill | 1,024 | scalars | 0.6030 | 0.6222 | 1,286 / 71,264 | 0 / 0 |
| Clear and refill | 1,024 | references | 0.6052 | 0.4530 | 1,287 / 71,296 | 0 / 0 |
| Construct | 64 | scalars | 0.0310 | 0.0294 | 1,351 / 95,840 | 7,680 / 0 |
| Construct | 64 | references | 0.0313 | 0.0299 | 1,352 / 95,872 | 7,680 / 0 |
| Construct | 1,024 | scalars | 0.3434 | 0.3167 | 1,335 / 456,288 | 97,920 / 0 |
| Construct | 1,024 | references | 0.3272 | 0.3110 | 1,336 / 456,320 | 97,920 / 0 |

The object and backing-growth counters cover the whole process, including
setup and warmup. The growth copy count covers one measured-size batch. In a
separate untimed pass, the fixture checks the dense sequence length and counts
the previously live slots each capacity change copies. Each such slot holds
eight bytes. Reserving the final capacity before adding entries removes those
copies and avoids 80 or 108 subsequent growths per batch. The reuse workloads
keep their existing sequence capacity and zero hash capacity. All variant
pairs recorded 29,826 collector root visits each. Collector child visits
matched or fell by nine. Collector time ranged from 0.16 to 0.27 ms per
process across both variants.

Every fill and range-clear median fell. Clear/refill medians fell in three
cases. The 1,024-element scalar clear/refill sample ranges overlapped, with
medians of 0.6030 ms for the loop and 0.6222 ms for the builtin.

The terminal table builder now clears its private rendered parts with
`table.clear`. On the same Mac, a batch of 16 builders with 64 rows and
three columns took 1.035 ms to reset with the loop and 0.887 ms with
`table.clear`. Repeated rendering took 2.099 ms with the loop and 1.978 ms
with `table.clear`. Both variants rendered the same text. These are medians
of seven batches with setup outside the timer.
