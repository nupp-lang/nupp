# x86-64 Linux baseline

Every gate on the compiler at b932b5e9e, the last accepted run on this
host. The raw numbers each report is computed from are beside it, under
`x86-64-linux/`.

| Host | |
| --- | --- |
| Processor | Intel(R) Xeon(R) Platinum 8488C, 16 cores |
| System | Linux 7.0.0-1021-aws x86_64 |
| Load at start | 1.00 |
| Started | 2026-12-23T22:55:00Z |
| HotSpot | 25.0.5.1+2 |
| GraalVM | 25.0.5.1 |
| Rust | 1.100.1 |
| wrk2 | 44a94c17d8e6a0bac8559b53da76848e430cb7a7 |

## Gate throughput

Are We Fast Yet against the faster managed runtime per benchmark, geometric mean at or below 1.0.

Status: **failed** (geometric mean is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| geometric mean | 126.793 | 123.396 to 129.679 | 1 | no |

| Benchmark | Reference | Ratio | Flat | Warm-up | Slowdown | No steady state |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| DeltaBlue | graalvm | 148.986 | 3 | 3 | 0 | 0 |
| Richards | hotspot | 216.769 | 3 | 3 | 0 | 0 |
| Json | graalvm | 40.3366 | 6 | 0 | 0 | 0 |
| CD | graalvm | 77.4333 | 3 | 0 | 3 | 0 |
| Havlak | graalvm | 226.968 | 4 | 2 | 0 | 0 |
| Bounce | graalvm | 245.041 | 3 | 0 | 0 | 3 |
| List | hotspot | 113.854 | 3 | 3 | 0 | 0 |
| Mandelbrot | hotspot | 19.6292 | 3 | 3 | 0 | 0 |
| NBody | graalvm | 220.194 | 2 | 3 | 1 | 0 |
| Permute | graalvm | 175.785 | 3 | 3 | 0 | 0 |
| Queens | graalvm | 215.397 | 3 | 3 | 0 | 0 |
| Sieve | hotspot | 89.3122 | 6 | 0 | 0 | 0 |
| Storage | graalvm | 157.718 | 2 | 3 | 1 | 0 |
| Towers | hotspot | 188.491 | 3 | 3 | 0 | 0 |

## Gate throughput-checkpoint

Are We Fast Yet against HotSpot limited to its C1 tier, geometric mean at or below 1.0.

Status: **failed** (geometric mean is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| geometric mean | 56.7085 | 55.9162 to 57.5206 | 1 | no |

| Benchmark | Reference | Ratio | Flat | Warm-up | Slowdown | No steady state |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| DeltaBlue | hotspot-c1 | 40.5598 | 4 | 1 | 0 | 1 |
| Richards | hotspot-c1 | 106.574 | 4 | 2 | 0 | 0 |
| Json | hotspot-c1 | 15.8779 | 6 | 0 | 0 | 0 |
| CD | hotspot-c1 | 36.5278 | 6 | 0 | 0 | 0 |
| Havlak | hotspot-c1 | 61.6684 | 5 | 1 | 0 | 0 |
| Bounce | hotspot-c1 | 76.1619 | 6 | 0 | 0 | 0 |
| List | hotspot-c1 | 86.9708 | 6 | 0 | 0 | 0 |
| Mandelbrot | hotspot-c1 | 16.1009 | 3 | 3 | 0 | 0 |
| NBody | hotspot-c1 | 195.718 | 2 | 3 | 1 | 0 |
| Permute | hotspot-c1 | 131.878 | 6 | 0 | 0 | 0 |
| Queens | hotspot-c1 | 67.8186 | 6 | 0 | 0 | 0 |
| Sieve | hotspot-c1 | 57.1126 | 6 | 0 | 0 | 0 |
| Storage | hotspot-c1 | 24.0801 | 4 | 1 | 1 | 0 |
| Towers | hotspot-c1 | 89.6066 | 6 | 0 | 0 | 0 |

## Gate native-throughput

Benchmarks Game subset against the native reference, geometric mean at or below 1.2.

Status: **failed** (geometric mean is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| geometric mean | 61.3272 | 61.0845 to 61.5758 | 1.2 | no |

| Benchmark | Reference | Ratio | Flat | Warm-up | Slowdown | No steady state |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| binary-trees | rust | 28.7493 | 9 | 0 | 1 | 0 |
| fannkuch-redux | rust | 35.9975 | 9 | 0 | 0 | 1 |
| fasta | rust | 27.3801 | 9 | 1 | 0 | 0 |
| k-nucleotide | rust | 14.3293 | 10 | 0 | 0 | 0 |
| mandelbrot | rust | 32.0543 | 10 | 0 | 0 | 0 |
| n-body | rust | 249.99 | 9 | 0 | 1 | 0 |
| reverse-complement | rust | 330.944 | 5 | 5 | 0 | 0 |
| spectral-norm | rust | 185.824 | 10 | 0 | 0 | 0 |

## Gate tail-latency

Frame and server fixtures, p99 and p999 each at or below 1.1 times the native reference.

Status: **failed** (frame update p99 is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| frame update p99 | 17.146 | 15.6716 to 25.8359 | 1.1 | no |
| frame update p999 | 20.8182 | 19.6237 to 36.1201 | 1.1 | no |
| server 50% p99 | 101323 | 101323 to 101542 | 1.1 | no |
| server 50% p999 | 90803.1 | 90515 to 91035 | 1.1 | no |
| server 80% p99 | 124004 | 123793 to 124426 | 1.1 | no |
| server 80% p999 | 106796 | 106333 to 107576 | 1.1 | no |

## Gate collector-fallbacks

No collector fallback on a hot path of the idiomatic fixtures.

Status: **unavailable** (no compiler emitted a fallback report)

## Gate rebuild

Compile fixtures within the owner's budgets.

Status: **unavailable** (no rebuild budgets are fixed yet)
