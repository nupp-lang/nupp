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
| `fib` | 0.158 | 0.584 | 3.7 |
| `loops` | 21.77 | 33.91 | 1.6 |
| `tables` | 0.253 | 0.943 | 3.7 |
| `strings` | 0.586 | 1.987 | 3.4 |
| `records` | 0.362 | 1.202 | 3.3 |
| `closures` | 0.345 | 1.399 | 4.1 |

## Where the time goes

The runtime's functions take 2,279,473 bytes for x86-64 on Linux and
913,188 for ARM64. The x86-64 selector writes one instruction or more for each
operation of the machine graph:

- An address is computed with its own additions, and never becomes a load's
  displacement or scaled index.
- A constant takes a ten-byte move, even one an instruction can hold.
- A loaded value and a shift's operands go through `rax` and `rcx`.
- A handler spills arguments it could keep.

The handler that copies one slot to another has 55 instructions.
