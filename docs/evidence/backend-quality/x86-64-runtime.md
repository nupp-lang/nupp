# Linked x86-64 runtime

`scripts/core-owned` builds the runtime with the owned backend on x86-64 as it
does on [ARM64](arm64-runtime.md), and `NUPP_CORE_OWNED=1` has
`scripts/core-self-build` and `nupp fixpoint --runtime core` build it. Every
function goes through the register allocator, and stitched code runs on it.

## VM workloads

One run of each body in
[`bench/vm/workloads.bench.nupp`](../../../bench/vm/workloads.bench.nupp) at
scale 1, after a warm-up run, with collection stopped. Both runtimes ran one
compiler bundle and gave the workloads' checksums. The host was a shared
virtual machine (Intel Xeon at 2.10 GHz, Linux), so these single runs show the
size of the gap and nothing finer. The generated-C runtime was built with
Clang 18.1.3.

| Workload | Generated C (s) | Owned (s) | Owned / generated C |
| --- | ---: | ---: | ---: |
| `fib` | 0.176 | 0.430 | 2.4 |
| `loops` | 20.69 | 27.92 | 1.3 |
| `tables` | 0.323 | 0.731 | 2.3 |
| `strings` | 0.658 | 1.342 | 2.0 |
| `records` | 0.353 | 0.737 | 2.1 |
| `closures` | 0.333 | 0.647 | 1.9 |

## Where the time goes

Compiling a small program takes 2.0 times the instructions of the generated-C
runtime (counted by Callgrind). The runtime's functions take 1,091,913 bytes for
x86-64 on Linux and 913,188 for ARM64. The handler that copies one slot to
another has 11 instructions.

What is left, as shares of the generated-C runtime's instructions:

- Calls and returns, 0.38. The owned runtime makes about six times as many as
  Clang's, which inlines small functions, and each keeps its return address in
  the arena: six instructions where `call` and `ret` are two.
- Spills and reloads, 0.25. A handler has ten registers for its values, and six
  of them arrive holding arguments.
- Copies, 0.14, of which half move a result into `rax`.
- Comparisons and branches, 0.17, mostly checks that inlining would remove.
