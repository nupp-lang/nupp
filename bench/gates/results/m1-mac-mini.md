# Apple M1 Mac mini baseline

Every gate on the compiler at b932b5e9e, the commit of the
[x86-64 Linux baseline](x86-64-linux.md). The raw numbers each report is
computed from are beside it, under `m1-mac-mini/`. The harness and fixtures
are newer than that commit: they add instruction counts, which change no time
or verdict.

| Host | |
| --- | --- |
| Processor | Apple M1, 8 cores |
| System | Darwin 24.3.0 arm64 |
| Load at start | 2.42 |
| Started | 2026-12-25T23:36:02Z |
| HotSpot | 25.0.5.1+2 |
| GraalVM | 25.0.5.1 |
| Rust | 1.100.1 |
| wrk2 | 44a94c17d8e6a0bac8559b53da76848e430cb7a7 |

## Conditions

- macOS photo analysis and Spotlight indexing ran through most of the gates,
  usually taking one to two cores between them. No other build or test ran
  beside a recorded result, except one 30-second sample during `throughput`
  that shows an unrelated `git` process.
- The server at 80% load is not a usable measurement on this host. Across six
  Rust runs in two passes, p99 was 40.6, 3.4, 3.5, 3.8, 300.5 and 25.4 ms,
  where the x86-64 host's three were all 2.4 ms. A slow reference makes the
  ratio look better than it is. The table holds the second pass, and
  `server-first-pass.json` holds the first, which gave 71166.5 for p99 and
  776.921 for p999.
- The Nupp server falls behind both request rates, so its latency is the
  length of its backlog and grows with the run. Those ratios say only that it
  can't keep up.
- The compile fixtures ran at `nice 10` with four build jobs, and each is one
  measurement.

## Gate throughput

Are We Fast Yet against the faster managed runtime per benchmark, geometric mean at or below 1.0.

Status: **failed** (geometric mean is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| geometric mean | 95.4311 | 92.7161 to 98.2396 | 1 | no |

| Benchmark | Reference | Ratio | Flat | Warm-up | Slowdown | No steady state |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| DeltaBlue | graalvm | 96.3589 | 3 | 3 | 0 | 0 |
| Richards | graalvm | 158.492 | 2 | 3 | 0 | 1 |
| Json | hotspot | 27.1194 | 6 | 0 | 0 | 0 |
| CD | hotspot | 90.3973 | 3 | 3 | 0 | 0 |
| Havlak | graalvm | 215.943 | 3 | 3 | 0 | 0 |
| Bounce | graalvm | 235.133 | 2 | 2 | 0 | 2 |
| List | hotspot | 79.919 | 4 | 2 | 0 | 0 |
| Mandelbrot | hotspot | 15.5778 | 4 | 2 | 0 | 0 |
| NBody | graalvm | 153.661 | 3 | 3 | 0 | 0 |
| Permute | hotspot | 113.213 | 2 | 4 | 0 | 0 |
| Queens | graalvm | 184.533 | 2 | 4 | 0 | 0 |
| Sieve | graalvm | 61.4916 | 3 | 3 | 0 | 0 |
| Storage | graalvm | 76.745 | 4 | 2 | 0 | 0 |
| Towers | hotspot | 144.917 | 3 | 3 | 0 | 0 |

Billions retired per process, start-up included. They decide no verdict, and
compare only one Nupp build with another on the same machine.

| Benchmark | Implementation | Instructions | Cycles |
| --- | --- | ---: | ---: |
| DeltaBlue | graalvm | 17.433 | 4.29418 |
| DeltaBlue | hotspot | 8.07496 | 2.20571 |
| DeltaBlue | hotspot-c1 | 11.289 | 2.91579 |
| DeltaBlue | nupp | 325.487 | 58.2763 |
| DeltaBlue | rust | 5.08527 | 1.00007 |
| Richards | graalvm | 15.1386 | 4.17331 |
| Richards | hotspot | 17.7421 | 4.10547 |
| Richards | hotspot-c1 | 32.0245 | 6.1474 |
| Richards | nupp | 2904.22 | 518.711 |
| Richards | rust | 18.0163 | 5.57663 |
| Json | graalvm | 24.9594 | 5.85459 |
| Json | hotspot | 18.6891 | 4.56787 |
| Json | hotspot-c1 | 41.1107 | 6.51234 |
| Json | nupp | 562.641 | 99.4063 |
| Json | rust | 16.5365 | 2.67464 |
| CD | graalvm | 24.1948 | 5.6482 |
| CD | hotspot | 11.179 | 2.67828 |
| CD | hotspot-c1 | 25.1218 | 4.64046 |
| CD | nupp | 933.308 | 169.444 |
| CD | rust | 8.12771 | 1.84397 |
| Havlak | graalvm | 32.9355 | 8.0667 |
| Havlak | hotspot | 19.4208 | 5.16704 |
| Havlak | hotspot-c1 | 54.9303 | 15.8026 |
| Havlak | nupp | 1977.48 | 436.322 |
| Havlak | rust | 40.8763 | 7.26293 |
| Bounce | graalvm | 6.69519 | 1.36706 |
| Bounce | hotspot | 5.15263 | 0.952384 |
| Bounce | hotspot-c1 | 11.4512 | 2.39835 |
| Bounce | nupp | 803.357 | 130.266 |
| Bounce | rust | 2.94966 | 0.582468 |
| List | graalvm | 8.99792 | 1.76334 |
| List | hotspot | 8.05398 | 1.48774 |
| List | hotspot-c1 | 10.9883 | 1.67574 |
| List | nupp | 612.602 | 99.8136 |
| List | rust | 9.35498 | 1.73404 |
| Mandelbrot | graalvm | 4.90687 | 3.17938 |
| Mandelbrot | hotspot | 3.06771 | 2.59448 |
| Mandelbrot | hotspot-c1 | 3.89303 | 2.70728 |
| Mandelbrot | nupp | 177.995 | 36.4136 |
| Mandelbrot | rust | 2.43947 | 2.34457 |
| NBody | graalvm | 5.37937 | 1.4799 |
| NBody | hotspot | 4.86101 | 1.24065 |
| NBody | hotspot-c1 | 4.63734 | 1.11818 |
| NBody | nupp | 667.785 | 116.345 |
| NBody | rust | 1.78244 | 0.439713 |
| Permute | graalvm | 10.7062 | 2.01285 |
| Permute | hotspot | 10.129 | 1.64958 |
| Permute | hotspot-c1 | 13.4568 | 2.0058 |
| Permute | nupp | 923.133 | 156.505 |
| Permute | rust | 6.43606 | 1.8407 |
| Queens | graalvm | 8.63586 | 1.81607 |
| Queens | hotspot | 5.44181 | 0.999873 |
| Queens | hotspot-c1 | 11.9069 | 1.99985 |
| Queens | nupp | 552.367 | 104.132 |
| Queens | rust | 4.117 | 0.737331 |
| Sieve | graalvm | 9.29765 | 2.26222 |
| Sieve | hotspot | 11.5062 | 2.10703 |
| Sieve | hotspot-c1 | 14.9817 | 2.38602 |
| Sieve | nupp | 658.543 | 105.518 |
| Sieve | rust | 8.62149 | 1.79893 |
| Storage | graalvm | 21.8991 | 5.32409 |
| Storage | hotspot | 9.22349 | 2.63621 |
| Storage | hotspot-c1 | 32.4951 | 11.7137 |
| Storage | nupp | 810.767 | 146.378 |
| Storage | rust | 116.067 | 19.9315 |
| Towers | graalvm | 9.81754 | 1.79736 |
| Towers | hotspot | 8.47099 | 1.28558 |
| Towers | hotspot-c1 | 16.6234 | 2.31599 |
| Towers | nupp | 856.125 | 148.412 |
| Towers | rust | 6.03684 | 1.00963 |

## Gate throughput-checkpoint

Are We Fast Yet against HotSpot limited to its C1 tier, geometric mean at or below 1.0.

Status: **failed** (geometric mean is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| geometric mean | 42.3228 | 42.0793 to 42.5321 | 1 | no |

| Benchmark | Reference | Ratio | Flat | Warm-up | Slowdown | No steady state |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| DeltaBlue | hotspot-c1 | 23.1239 | 3 | 3 | 0 | 0 |
| Richards | hotspot-c1 | 88.3323 | 4 | 1 | 0 | 1 |
| Json | hotspot-c1 | 15.9462 | 6 | 0 | 0 | 0 |
| CD | hotspot-c1 | 38.8108 | 6 | 0 | 0 | 0 |
| Havlak | hotspot-c1 | 27.3552 | 6 | 0 | 0 | 0 |
| Bounce | hotspot-c1 | 59.6501 | 5 | 1 | 0 | 0 |
| List | hotspot-c1 | 68.2732 | 5 | 1 | 0 | 0 |
| Mandelbrot | hotspot-c1 | 14.5665 | 6 | 0 | 0 | 0 |
| NBody | hotspot-c1 | 129.683 | 3 | 3 | 0 | 0 |
| Permute | hotspot-c1 | 87.0684 | 5 | 1 | 0 | 0 |
| Queens | hotspot-c1 | 57.9664 | 5 | 1 | 0 | 0 |
| Sieve | hotspot-c1 | 48.7414 | 6 | 0 | 0 | 0 |
| Storage | hotspot-c1 | 12.7699 | 6 | 0 | 0 | 0 |
| Towers | hotspot-c1 | 70.7928 | 4 | 2 | 0 | 0 |

Billions retired per process, start-up included. They decide no verdict, and
compare only one Nupp build with another on the same machine.

| Benchmark | Implementation | Instructions | Cycles |
| --- | --- | ---: | ---: |
| DeltaBlue | graalvm | 17.433 | 4.29418 |
| DeltaBlue | hotspot | 8.07496 | 2.20571 |
| DeltaBlue | hotspot-c1 | 11.289 | 2.91579 |
| DeltaBlue | nupp | 325.487 | 58.2763 |
| DeltaBlue | rust | 5.08527 | 1.00007 |
| Richards | graalvm | 15.1386 | 4.17331 |
| Richards | hotspot | 17.7421 | 4.10547 |
| Richards | hotspot-c1 | 32.0245 | 6.1474 |
| Richards | nupp | 2904.22 | 518.711 |
| Richards | rust | 18.0163 | 5.57663 |
| Json | graalvm | 24.9594 | 5.85459 |
| Json | hotspot | 18.6891 | 4.56787 |
| Json | hotspot-c1 | 41.1107 | 6.51234 |
| Json | nupp | 562.641 | 99.4063 |
| Json | rust | 16.5365 | 2.67464 |
| CD | graalvm | 24.1948 | 5.6482 |
| CD | hotspot | 11.179 | 2.67828 |
| CD | hotspot-c1 | 25.1218 | 4.64046 |
| CD | nupp | 933.308 | 169.444 |
| CD | rust | 8.12771 | 1.84397 |
| Havlak | graalvm | 32.9355 | 8.0667 |
| Havlak | hotspot | 19.4208 | 5.16704 |
| Havlak | hotspot-c1 | 54.9303 | 15.8026 |
| Havlak | nupp | 1977.48 | 436.322 |
| Havlak | rust | 40.8763 | 7.26293 |
| Bounce | graalvm | 6.69519 | 1.36706 |
| Bounce | hotspot | 5.15263 | 0.952384 |
| Bounce | hotspot-c1 | 11.4512 | 2.39835 |
| Bounce | nupp | 803.357 | 130.266 |
| Bounce | rust | 2.94966 | 0.582468 |
| List | graalvm | 8.99792 | 1.76334 |
| List | hotspot | 8.05398 | 1.48774 |
| List | hotspot-c1 | 10.9883 | 1.67574 |
| List | nupp | 612.602 | 99.8136 |
| List | rust | 9.35498 | 1.73404 |
| Mandelbrot | graalvm | 4.90687 | 3.17938 |
| Mandelbrot | hotspot | 3.06771 | 2.59448 |
| Mandelbrot | hotspot-c1 | 3.89303 | 2.70728 |
| Mandelbrot | nupp | 177.995 | 36.4136 |
| Mandelbrot | rust | 2.43947 | 2.34457 |
| NBody | graalvm | 5.37937 | 1.4799 |
| NBody | hotspot | 4.86101 | 1.24065 |
| NBody | hotspot-c1 | 4.63734 | 1.11818 |
| NBody | nupp | 667.785 | 116.345 |
| NBody | rust | 1.78244 | 0.439713 |
| Permute | graalvm | 10.7062 | 2.01285 |
| Permute | hotspot | 10.129 | 1.64958 |
| Permute | hotspot-c1 | 13.4568 | 2.0058 |
| Permute | nupp | 923.133 | 156.505 |
| Permute | rust | 6.43606 | 1.8407 |
| Queens | graalvm | 8.63586 | 1.81607 |
| Queens | hotspot | 5.44181 | 0.999873 |
| Queens | hotspot-c1 | 11.9069 | 1.99985 |
| Queens | nupp | 552.367 | 104.132 |
| Queens | rust | 4.117 | 0.737331 |
| Sieve | graalvm | 9.29765 | 2.26222 |
| Sieve | hotspot | 11.5062 | 2.10703 |
| Sieve | hotspot-c1 | 14.9817 | 2.38602 |
| Sieve | nupp | 658.543 | 105.518 |
| Sieve | rust | 8.62149 | 1.79893 |
| Storage | graalvm | 21.8991 | 5.32409 |
| Storage | hotspot | 9.22349 | 2.63621 |
| Storage | hotspot-c1 | 32.4951 | 11.7137 |
| Storage | nupp | 810.767 | 146.378 |
| Storage | rust | 116.067 | 19.9315 |
| Towers | graalvm | 9.81754 | 1.79736 |
| Towers | hotspot | 8.47099 | 1.28558 |
| Towers | hotspot-c1 | 16.6234 | 2.31599 |
| Towers | nupp | 856.125 | 148.412 |
| Towers | rust | 6.03684 | 1.00963 |

## Gate native-throughput

Benchmarks Game subset against the native reference, geometric mean at or below 1.2.

Status: **failed** (geometric mean is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| geometric mean | 42.3872 | 42.1451 to 42.6327 | 1.2 | no |

| Benchmark | Reference | Ratio | Flat | Warm-up | Slowdown | No steady state |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| binary-trees | rust | 5.82178 | 10 | 0 | 0 | 0 |
| fannkuch-redux | rust | 33.245 | 10 | 0 | 0 | 0 |
| fasta | rust | 19.2814 | 9 | 0 | 1 | 0 |
| k-nucleotide | rust | 9.61792 | 10 | 0 | 0 | 0 |
| mandelbrot | rust | 26.3505 | 9 | 0 | 0 | 1 |
| n-body | rust | 206.271 | 9 | 1 | 0 | 0 |
| reverse-complement | rust | 273.835 | 9 | 1 | 0 | 0 |
| spectral-norm | rust | 195.054 | 10 | 0 | 0 | 0 |

Billions retired per process, start-up included. They decide no verdict, and
compare only one Nupp build with another on the same machine.

| Benchmark | Implementation | Instructions | Cycles |
| --- | --- | ---: | ---: |
| binary-trees | hotspot | 9.06033 | 1.75036 |
| binary-trees | nupp | 582.016 | 120.964 |
| binary-trees | rust | 131.17 | 20.8265 |
| fannkuch-redux | hotspot | 4.75916 | 1.42654 |
| fannkuch-redux | nupp | 197.61 | 32.123 |
| fannkuch-redux | rust | 1.9619 | 0.970883 |
| fasta | hotspot | 5.80365 | 4.70295 |
| fasta | nupp | 391.311 | 71.8746 |
| fasta | rust | 3.82807 | 3.80366 |
| k-nucleotide | hotspot | 38.058 | 10.85 |
| k-nucleotide | nupp | 243.894 | 52.3233 |
| k-nucleotide | rust | 17.8361 | 5.43901 |
| mandelbrot | hotspot | 6.58244 | 4.07786 |
| mandelbrot | nupp | 504.496 | 101.504 |
| mandelbrot | rust | 6.80168 | 3.79446 |
| n-body | hotspot | 3.7904 | 1.09829 |
| n-body | nupp | 530.425 | 92.6684 |
| n-body | rust | 1.62876 | 0.45254 |
| reverse-complement | hotspot | 3.50569 | 0.959477 |
| reverse-complement | nupp | 436.974 | 85.226 |
| reverse-complement | rust | 1.36643 | 0.323491 |
| spectral-norm | hotspot | 2.20023 | 0.645876 |
| spectral-norm | nupp | 368.784 | 70.3428 |
| spectral-norm | rust | 1.42377 | 0.365792 |

## Gate tail-latency

Frame and server fixtures, p99 and p999 each at or below 1.1 times the native reference.

Status: **failed** (frame update p99 is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| frame update p99 | 63.7033 | 57.3519 to 66.5902 | 1.1 | no |
| frame update p999 | 41.3784 | 39.6427 to 43.6547 | 1.1 | no |
| server 50% p99 | 81704.5 | 81660.6 to 81968.5 | 1.1 | no |
| server 50% p999 | 65831.1 | 64666.2 to 67808.8 | 1.1 | no |
| server 80% p99 | 5177.25 | 1017.03 to 81098.4 | 1.1 | no |
| server 80% p999 | 626.223 | 568.031 to 20368.8 | 1.1 | no |

Billions retired per process, start-up included. They decide no verdict, and
compare only one Nupp build with another on the same machine.

| Benchmark | Implementation | Instructions | Cycles |
| --- | --- | ---: | ---: |
| frame update | nupp | 177.299 | 77.0595 |
| frame update | rust | 1.74036 | 2.64504 |
| frame snapshot | nupp | 10415.4 | 2465.03 |
| frame snapshot | rust | 1.88359 | 0.882343 |
| server 50% | nupp | 599.306 | 186.43 |
| server 50% | rust | 1342.73 | 462.576 |
| server 80% | nupp | 595.201 | 191.409 |
| server 80% | rust | 2141.78 | 709.413 |

## Gate collector-fallbacks

No collector fallback on a hot path of the idiomatic fixtures.

Status: **unavailable** (no compiler emitted a fallback report)

## Gate rebuild

Compile fixtures within the owner's budgets.

Status: **failed** (cold-self-build (s) is above its bar)

| Measure | Point | 95% interval | Bar | Passed |
| --- | ---: | --- | ---: | --- |
| cold-self-build (s) | 213.829 | 213.829 to 213.829 | 120 | no |
| body-self-build (s) | 77.5916 | 77.5916 to 77.5916 | 20 | no |
| layout-self-build (s) | 95.3107 | 95.3107 to 95.3107 | 45 | no |
| first-diagnostic (s) | 9.22906 | 9.22906 to 9.22906 | 0.1 | no |
| dev-binary (s) | 82.2645 | 82.2645 to 82.2645 | 0.5 | no |
| peak-rss (GiB) | 2.29926 | 2.29926 to 2.29926 | 2.5 | yes |

The same measures beside the x86-64 host:

| Measure | M1 Mac mini | x86-64 Linux |
| --- | ---: | ---: |
| cold-self-build | 213.83 s | 275.88 s |
| body-self-build | 77.59 s | 106.36 s |
| layout-self-build | 95.31 s | 121.93 s |
| first-diagnostic | 9.23 s | 12.46 s |
| dev-binary | 82.26 s | 109.83 s |
| peak-rss | 2.30 GiB | 2.21 GiB |
