---
order: 600
---

# Performance

A Nupp program runs on the Nupp core. The compiler lowers checked source to
core instructions, one function at a time.

`nupp bc` prints the instructions a file lowers to, beside the source line
each one came from:

```bash
nupp bc src/sum.nupp
```

For this loop over a `{number}`:

```nupp
local function sum(values: {number}): number
    local total = 0.0
    for i = 1, #values do
        total = total + values[i]
    end
    return total
end

print(sum({1.0, 2.0, 3.0}))
```

the listing shows the loop body as two instructions, `GetIdx` reading an
element and `Add` accumulating it:

```text
  4 |         total = total + values[i]            | 0006 GetIdx 6 1 4
    |                                              | 0007 Add 7 7 6
  5 |     end
```

Each row is the instruction's index in its function, its opcode and its
operands. Where an operand only numbers something, a `;` names it: the
constant a `K` loads, as in `0004 K 7 2  ; 0.0`, or the instruction a jump
goes to, as in `0015 Jmp -10  ; -> 0006`. A line that compiled to nothing,
such as `end`, has nothing beside it.

The listing is the same on every machine and needs no warm-up, so it answers
what a construct lowers to. `nupp bc --json` returns the same listing by
function, with `backend` set to `"core"`.

## Native execution

The VM can use just-in-time (JIT) compilation for hot functions. The
bytecode listing shows what the VM starts with. Use a benchmark to measure
the cost of executing it, including any warm-up.

For [ahead-of-time compilation](ahead-of-time/index.md), `@aot` checks a
function against a restricted set of operations. A
[GPU kernel](ahead-of-time/gpu.md) also needs a binary target with
`aot = "require"` and GPU support enabled.

## Measuring

Read the bytecode to see what a construct lowers to, and measure to see what it
costs:

- [Benchmarks](benchmarks.md) runs each case in its own process, replicates
  across processes, and says when a difference is not yet a difference.
- [Ahead-of-time compilation](ahead-of-time/index.md) covers `@aot` and vector
  code through `simd`.
