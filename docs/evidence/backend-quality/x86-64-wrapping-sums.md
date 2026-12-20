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

## Linux comparison after removing unused constants

Source `930e55bbea0f4ef6604cca3243488081aa70933b` avoids loading constants
whose values are already encoded in vector load displacements. The
[second hosted run](https://github.com/nupp-lang/nupp/actions/runs/50536494340)
passed the four correctness checks on each native x86-64 platform and
repeated the five alternating pairs on Linux with the same compiler flags
and iteration count. All results agreed.

| Mode | Median owned / Clang ticks | Pair range |
| --- | ---: | ---: |
| Plain | 1.043 | 1.033–1.046 |
| Speculative | 1.037 | 1.015–1.048 |

The median gap fell from about 51% to 4%. The parity gate remains open.
The hosted artifact includes the ten raw pairs and compiler digests. The
pinned macOS fixpoint reproduced bundle
`bc93073a986256336ed6c2698edd50cfc366a6055a4529f64ac0b68c2c530ac3`.

## Linux comparison with signed immediates

Source `ccc3626a5bab64ad95747013301c827a909874a5` uses sign-extended immediates
for the vector loop's pointer step, counter, and comparison. The hot loop
has 36 instructions, down from 42, and the normalized checked graph is
unchanged. The pinned macOS fixpoint reproduced bundle
`0c468356f7e1e0e988c57bdf18890a891c64cbc36bb2dbeb1bce9394f5092aeb`.

The [third hosted run](https://github.com/nupp-lang/nupp/actions/runs/50552140661)
passed all four Linux correctness checks. Five alternating pairs per mode
used Clang 23.1.1 at `-O2`. Every result agreed.

| Mode | Median owned / Clang ticks | Pair range |
| --- | ---: | ---: |
| Plain | 1.031 | 1.019–1.040 |
| Speculative | 1.031 | 1.024–1.066 |

Both medians exceeded Clang's by 3.1% in that run.

## Linux comparison reusing the subtract flags

Source `962ee533cedc8d35db555410fa0272e329d6f641` branches on the preceding
64-bit subtract when the graph compares its result with zero. The hot
loop fell from 36 to 35 instructions. The pinned macOS fixpoint reproduced
bundle `58d80fa6b7e7b20470725fa88ca67f20010b747908b62d511131df24402c9899`.

The [fourth hosted run](https://github.com/nupp-lang/nupp/actions/runs/50560176059)
passed all four correctness checks on each native x86-64 platform.
The same checked wrapping-sum graph ran under both renderers on Linux
using Clang 23.1.1 at `-O2`. All ten paired results agreed.

| Mode | Median owned / Clang ticks | Pair range |
| --- | ---: | ---: |
| Plain | 1.028 | 1.016–1.042 |
| Speculative | 1.042 | 1.014–1.047 |

## Signed byte displacements

Source `c6e5447eeaf7338f7e7a50785406d08f322e5334` points to the middle
of each 256-byte block. All 16 vector loads then fit a signed byte
displacement, from −128 through 112. The loop shrank from 216 to 192 bytes
and kept the same 35 instructions.

The [Linux run](https://github.com/nupp-lang/nupp/actions/runs/50583397832/job/156081315927)
compared the same checked graph with Clang 23.1.1 at `-O2`. Each execution
completed 39,062 iterations. The pairs alternated which renderer ran first.
Both renderers returned the same results in all ten pairs.

| Mode | Median owned / Clang ticks | Pair range |
| --- | ---: | ---: |
| Plain | 0.896 | 0.894–0.910 |
| Speculative | 0.902 | 0.876–0.996 |

The owned loop used fewer ticks in every pair. The medians were 10.4% lower
in plain mode and 9.8% lower in speculative mode. These measurements cover
the `wsum` loop on this Linux x86-64 runner.

The Linux and [Windows checks](https://github.com/nupp-lang/nupp/actions/runs/50583397832/job/156081316190)
each passed all four native cases. The pinned macOS fixpoint reproduced
compiler bundle
`a8b1fa6169093d205ae0a3d9cd6486c0160d92996b8dd31e5c4963fa07235f7f`.
