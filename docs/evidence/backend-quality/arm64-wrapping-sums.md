# ARM64 wrapping sums

On an Apple M5 Pro with Clang 23.1.1, `pegraphstagetest` ran the same checked
`wsum` graph through both backends at revision `3e74c02a7`. Each iteration
summed 4,096 words and both backends returned identical results. These are
the lowest of nine measurements, in nanoseconds per word.

| Pipeline | Owned ARM64 | Clang `-O2` | Owned / Clang |
| --- | ---: | ---: | ---: |
| Plain | 0.03969 | 0.03978 | 0.9976 |
| Speculating | 0.03975 | 0.04009 | 0.9915 |

The vector loop sums 32 words per iteration across eight accumulators. The
ARM64 selector pairs adjacent loads and branches on the decrement's flags.
The graph combines partial sums as a tree before returning to the scalar
loop for the remaining words.
