# Linked x86-64 runtime

`scripts/core-owned` builds the runtime with the owned backend on x86-64 as it
does on [ARM64](arm64-runtime.md), and `NUPP_CORE_OWNED=1` has
`scripts/core-self-build` and `nupp fixpoint --runtime core` build it. Every
function goes through the register allocator, and stitched code runs on it.

## VM workloads

The least time each body in
[`bench/vm/workloads.bench.nupp`](../../../bench/vm/workloads.bench.nupp) took
at scale 1, of four runs in each of three processes, the two runtimes taking
turns. `loops` ran once for each. Both runtimes ran one compiler bundle and gave
the workloads' checksums. The host was a shared virtual machine (Intel Xeon at
2.10 GHz, Linux), where one body's runs differed by up to twice, so these show
the size of the gap and nothing finer. The generated-C runtime was built with
Clang 18.1.3.

| Workload | Generated C (s) | Owned (s) | Owned / generated C |
| --- | ---: | ---: | ---: |
| `fib` | 0.139 | 0.245 | 1.8 |
| `loops` | 25.37 | 28.22 | 1.1 |
| `tables` | 0.265 | 0.330 | 1.2 |
| `strings` | 0.652 | 0.757 | 1.2 |
| `records` | 0.293 | 0.390 | 1.3 |
| `closures` | 0.273 | 0.395 | 1.4 |

## Where the time goes

Compiling a small program takes 1.5 times the instructions of the generated-C
runtime (counted by Callgrind), and took 2.0 times before the bodies of small
functions went in place of calls. The runtime's functions take 1,170,489 bytes
for x86-64 on Linux and 1,040,164 for ARM64. The handler that copies one slot to
another has 11 instructions.

What is left, as shares of the generated-C runtime's instructions:

- Comparisons and branches, 0.14.
- Spills and reloads, 0.10. A handler has ten registers for its values, and six
  of them arrive holding arguments.
- Calls and returns, 0.09. Each keeps its return address in the arena: six
  instructions where `call` and `ret` are two.
- Loads, 0.06, and copies, 0.04.
