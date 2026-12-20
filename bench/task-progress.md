# Native task progress overhead

Run `./bin/nupp run bench/task-progress.lua` with the native core built
from the revision under test. Pass `control` to the same script with a
pre-inspection native core to run the existing task cases.

The following run used an Apple M5 Pro on macOS 26.6, with 2,000 warmup
operations and 20,000 measured operations per case. The control CLI
generation was `e9a10da3cfeb`. The candidate was `10f8354a9f9c`,
built from `a828986cb97e`.

| Case | Control µs/op | Candidate µs/op |
| --- | ---: | ---: |
| Spawn and await with inspection disabled | 9.367 | 9.538 |
| Plain checkpoints | 1.971 | 2.097 |
| Frequent reports | | 0.561 |
| Snapshot reads | | 0.928 |

The checkpoint case took 0.126 µs more per operation in this pair. A
one-second sample at 1 ms intervals during a checkpoint-only loop found
the core VM's constant loads (55 leaf samples), checked calls (36), and
frame initialization (31) at the top of the active thread's stack.
The scheduler's native park appeared in 21 stacks at its hottest sampled
instruction. This run shows the checkpoint cost with the new reporting
surface and remains a single local comparison.
