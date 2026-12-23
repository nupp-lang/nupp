# Benchmarks Game subset

Eight programs from the Computer Language Benchmarks Game, each in Nupp
(`nupp/`), Java (`java/`) and Rust (`rust/`), for the `native-throughput`
performance gate
([performance gates](../../specs/todo/performance/performance-gates.md#benchmarks-game-subset)):
binary-trees, fannkuch-redux, fasta, k-nucleotide, mandelbrot, n-body,
reverse-complement and spectral-norm.

They are the plainest correct programs, not the game's tuned entries: single
threaded, with no explicit SIMD and no `unsafe`, and the same algorithm, data
layout and output formatting in all three languages.

Each language has one driver, `bgame NAME N ITERATIONS OUTPUT [INPUT]`, which
runs a program ITERATIONS times in one process, writes the first output to
OUTPUT and prints each iteration's wall time in seconds. k-nucleotide and
reverse-complement read INPUT, a fasta output, once before the first iteration.

`sizes` names each program's smallest size and the size the gate times.
`expected/` holds the game's reference outputs for the smallest sizes
(`notices/benchmarks-game.txt`), and `expected/digests` the SHA-256 of each
program's output at the timed sizes, which every version wrote; after changing
a timed size, record them again with
`bench/gates/fixtures/benchmarks-game/run --digests`. `nupp/tests/programstest.nupp`
checks the Nupp versions against the reference outputs in process.

`bench/gates/fixtures/benchmarks-game/run RESULT` builds all three, checks every
version's output before timing it, and writes the gate's result: five processes
of twenty iterations per version by default, `BGAME_QUICK=1` for a smoke run at
the smallest sizes. Its header lists the other settings.
