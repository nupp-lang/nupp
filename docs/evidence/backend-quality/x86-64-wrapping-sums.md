# x86-64 wrapping sums

The SSE2 selector passed the four native vector and interpreter-comparison
checks on Linux x86-64 and Windows x86-64. Those checks cover packed
instructions, Win64 vector register preservation, wrapping sums with a scalar
remainder, and generated programs. The [hosted run](https://github.com/nupp-lang/nupp/actions/runs/50531500946)
checked source `91437ad965a0fc812c23e2b8c3a0071f641b4d1e`.
The pinned macOS fixpoint reproduced compiler bundle
`1d1c7fa6ed7ab978606744b2721bc7f59a5ab87d32a894f3f6bf136e3bb6e353`.

## First Linux comparison

Both renderers ran the same checked wrapping-sum graph. Clang 23.1.1 used
`-O2`. Five pairs per mode alternated which renderer ran first. All results
agreed. Each execution completed 39,062 iterations.

| Mode | Median owned / Clang ticks | Pair range |
| --- | ---: | ---: |
| Plain | 1.508 | 1.499–1.517 |
| Speculative | 1.508 | 1.456–1.511 |

The measured ratios exceed the phase's parity target. The hosted run's Linux
artifact contains the raw pairs and both platforms publish their correctness
and compiler digests.
