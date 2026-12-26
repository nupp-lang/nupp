---
category: Compiler
---

# Arm64 owned backend

The owned backend's two targets become two directories that implement one
`Backend` record, and the arm64 one is held to `clang -O2` on the same graph,
as the [x86-64 backend](../../done/compiler/owned-backend-x86-64.md#tasks)
already is. It is phase 5 of the
[core rewrite](../planning/rewrite-core.md#phases), beside the
[optimizing tier](optimizing-tier.md#design), and it builds what
[source layout and extension](../../design/planning/rewrite-core/handlers-and-staging.md#source-layout-and-extension)
fixes for backends.

```text
graph
  lower     shared: graph to machine IR
  backend   one directory per target, picked from a constant list at build time
              target, registers, select, allocate, encode, write
```

## Requirements

- R1. A backend is one directory implementing the `Backend` record: target
  description, registers and calling conventions, selection rules per graph
  operation family, register allocator, encoder and object writer. The build
  picks backends from a constant list, so no instruction is lowered through a
  table looked up at run time, and adding a target adds a directory and one
  list entry.
- R2. The arm64 and x86-64 backends implement the same record from their own
  directories, and no code outside a backend branches on the target.
- R3. A graph operation a backend does not select lowers as a call to the
  handler of the instruction it came from, and a completeness test fails when
  a backend leaves an operation with neither.
- R4. Moving the x86-64 backend changes none of its output.
- R5. Arm64 code calls C by the platform's convention on Linux, macOS and
  Windows on Arm.
- R6. On the same graph arm64 code is no slower than the pinned `clang -O2`,
  on the loops the x86-64 backend's `clang-comparison` holds it to.
- R7. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires.

## Design

### Baseline

Arm64 was the owned backend's first target
([E1](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#e1-arm64-encoding-and-execution))
and x86-64 its second
([E4](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#e4-x86-64)).
Both lived in `src/nupp/compiler/s0/`, which `arm64-directory` split into
[the directories below](#layout):

| Part | Arm64 | x86-64 | Shared |
| --- | --- | --- | --- |
| Target and registers | `arm64target.nupp` | `x64target.nupp`, `x64abi.nupp` | |
| Selection | `select.nupp` (2,707 lines) | `x64select.nupp`, `x64scalar.nupp`, `x64convert.nupp` | |
| Encoder | `arm64.nupp` | `x64.nupp`, `x64code.nupp` | |
| C boundary | | `x64entry.nupp`, `win64leaf.nupp`, `win64stack.nupp` | |
| Allocation | | | `allocate.nupp`, `allocationcheck.nupp` |
| Lowering and machine IR | | | `nativegraph.nupp`, `ir.nupp`, `reader.nupp`, `literal.nupp`, `oracle.nupp`, `link.nupp` |

There was no record. `pe/graphstage.nupp` branched on `forX64`, calling
`x64select.allocateRegisters` and `x64select.run` on one side and
`allocate.run(…, select.target())` and `select.run` on the other, and placed
code with `x64.place` or arm64 `BL` veneers. `core/x64runtime.nupp`,
`core/armruntime.nupp` and their neighbours require target modules directly.

[`docs/evidence/backend-quality/`](../../../docs/evidence/backend-quality/README.md)
records both targets against Clang 23.1.1 at `-O2` through the C rendering
in `src/nupp/core/stencils/render.nupp`, and `BACKEND_CLANG_VERSION` in
`scripts/toolchain.pins` pins the version.

### The record

`src/nupp/compiler/backend/backend.nupp` declares the record, and
`src/nupp/compiler/backend/list.nupp` holds the constant list of backends the
build includes. A field is a closed record of functions or a constant table,
so the compiler sees through every call.

| Field | Holds |
| --- | --- |
| `target` | Name, the triples it serves, pointer size, vector width and the features it selects for |
| `registers` | Banks, the pinned context, frame, dispatch, image and spill registers, the Nupp convention and each platform's C convention |
| `select` | One selection function per graph operation family, in a table indexed by the family's constant |
| `allocate` | The allocator's `allocate.Target` and the allocator to run |
| `encode` | Machine IR to bytes and relocations |
| `write` | Placement in executable pages, entries of the image's native code section, and assembler data for the platform linker |

The object writer writes no Mach-O, ELF or COFF, as the owned backend's
[non-goals](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#non-goals)
say: assembler data reaches the platform linker, and everything else is
placed by the bridge or the image loader.

### Layout

| Directory | Holds |
| --- | --- |
| `src/nupp/compiler/backend/` | The record, the list, the machine IR, the lowering from graph to machine IR, the allocator and its checker, the literal reader and the oracle |
| `src/nupp/compiler/backend/arm64/` | The arm64 target, selection split by operation family into files under a thousand lines, the encoder and veneer placement |
| `src/nupp/compiler/backend/x64/` | The x86-64 target, selection, scalar and conversion forms, the encoder and the System V and Win64 C boundaries |

`src/nupp/compiler/s0/` is gone. Callers in `pe/` reach a target only through
the list. Those in `core/`, such as `core/link.nupp` and `core/x64runtime.nupp`,
still require target modules until `arm64-x64-moved`.

### Selection and the handler call

The operation families are the graph's: scalar arithmetic, compare and
branch, conversions, memory, calls and tail calls, vectors, guards and exits,
and safepoints. A backend's `select` table either has a function for a family
or names it as lowered by handler call. A handler call writes the operands the
instruction reads to their canonical slots, calls the instruction's handler
with the handler ABI and reads its results back, so a new instruction is
correct on every backend the day it lands. The completeness test enumerates
the families from the graph's declarations and every backend in the list.

### Conventions

Nupp code shares one convention: the context, frame, dispatch table, image
and spill base stay pinned (`x19` to `x23` on arm64), and a function preserves
`x25` to `x29` for its caller. `x18` is never allocated, since Apple and
Windows reserve it. Platform conventions apply only at C calls, by signature:

| Platform | Differences the C boundary handles |
| --- | --- |
| Linux arm64 | AAPCS64 |
| macOS arm64 | The caller extends arguments narrower than 32 bits, and variadic arguments go on the stack |
| Windows on Arm | `x18` holds the thread block, and variadic float arguments travel in integer registers |

All three preserve only the low 64 bits of `v8` to `v15`.

### Measurement

`NUPP_PE_MEASURE=1 ./bin/nupp test --fresh --case=pegraphstagetest/test_measure`
times `toggle`, `moves`, `branchy`, `sum`, `sums`, `cells` and `wsum` through
the owned backend and the pinned clang on the same graph, as the x86-64
backend's `clang-comparison` does. A loop slower than clang's is a defect to
fix in the graph or the backend, whichever can see the difference. Compile
latency per function and per machine instruction is reported by pass beside
it. The optimizing tier's `opt-backend-quality` extends the comparison to the
gate fixtures' hot functions once tier 2 builds them.

### Rejected alternatives

- **Selecting a backend at run time through a table.** It puts a dynamic
  lookup on every lowered instruction, which the compiler cannot see through.
- **A target-independent selector with per-target patterns.** Each target's
  machine-level work (immediates, fused compares, addressing) is where its
  speed comes from, and a shared matcher would carry both targets' cases.
- **Waiting for the stencil tier before moving the backends.** The stencil tier
  copies code the C compiler built and lowers nothing through these modules, so
  the record and the directories landed before it. The tasks from
  `arm64-x64-moved` on still wait.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_arm64_record["arm64-record Put both backends behind the Backend record"]
    arm64_stencils_landed["arm64-stencils-landed Wait for stencil-tier on main"]
    arm64_backend_record["arm64-backend-record Define the Backend record and the backend list (R1)"]
    arm64_directory["arm64-directory Move the arm64 backend into its own directory (R1, R2)"]
    arm64_x64_moved["arm64-x64-moved Move the x86-64 backend onto the same record (R2, R4)"]
    arm64_completeness["arm64-completeness Test that every backend covers every graph operation (R3)"]
  end
  subgraph phase_arm64_conventions["arm64-conventions Call C by each arm64 platform's convention"]
    arm64_c_boundary["arm64-c-boundary Follow the Linux, Apple and Windows on Arm C conventions (R5)"]
  end
  subgraph phase_arm64_parity["arm64-parity Hold arm64 output to clang -O2"]
    arm64_clang_comparison["arm64-clang-comparison Measure arm64 against clang -O2 on the same graph (R6)"]
    arm64_compile_latency["arm64-compile-latency Report compile latency by pass on both backends"]
  end
  arm64_stencils_landed --> arm64_backend_record
  arm64_backend_record --> arm64_directory
  arm64_directory --> arm64_x64_moved
  arm64_x64_moved --> arm64_completeness
  arm64_completeness --> arm64_c_boundary
  arm64_c_boundary --> arm64_clang_comparison
  arm64_clang_comparison --> arm64_compile_latency
```
<!-- /task-graph -->

## Tasks

- [ ] `arm64-record` Put both backends behind the `Backend` record (**PHASE**)
  - [ ] `arm64-stencils-landed` Wait for stencil-tier on main (**MANUAL**)
    - `specs/done/compiler/stencil-tier.md` exists on `main`.
  - [x] `arm64-backend-record` Define the `Backend` record and the backend list (R1)
    - `src/nupp/compiler/backend/backend.nupp` declares the record's six fields and `list.nupp` lists the backends the build includes as a constant, and an in-process test lowers one graph through each listed backend by the record alone.
  - [x] `arm64-directory` Move the arm64 backend into its own directory (R1, R2)
    - `src/nupp/compiler/backend/arm64/` implements the record with no file over a thousand lines, the shared modules are in `src/nupp/compiler/backend/`, and `s0arm64test`, `s0selectiontest` and `nativegraphcontracttest` pass with the assembler cases' golden data unchanged.
  - [ ] `arm64-x64-moved` Move the x86-64 backend onto the same record (R2, R4)
    - `src/nupp/compiler/backend/x64/` implements the record, every x86-64 golden encoding and the System V and Win64 boundary tests pass byte for byte, `src/nupp/compiler/s0/` is gone, and no module outside `src/nupp/compiler/backend/` requires a target's modules.
  - [ ] `arm64-completeness` Test that every backend covers every graph operation (R3)
    - A test fails when a listed backend has neither a selection nor a handler call for a graph operation family, a fixture backend that drops one fails it, and a fixture backend that leaves a family to the handler call passes it and runs that family's conformance cases to the interpreter's results.
- [ ] `arm64-conventions` Call C by each arm64 platform's convention (**PHASE**)
  - [ ] `arm64-c-boundary` Follow the Linux, Apple and Windows on Arm C conventions (R5)
    - An in-process ABI test calls a C function of each signature class, with narrow, variadic and float arguments, from compiled code on Linux arm64, macOS arm64 and Windows on Arm, and every argument and result arrives as C sent it.
- [ ] `arm64-parity` Hold arm64 output to `clang -O2` (**PHASE**)
  - [ ] `arm64-clang-comparison` Measure arm64 against `clang -O2` on the same graph (R6)
    - `pegraphstagetest`'s `toggle`, `moves`, `branchy`, `sum`, `sums`, `cells` and `wsum` on arm64 are each no slower than the pinned `clang -O2` on the same graph through `clang-comparison`'s rendering on the M5 Pro and on Linux arm64, and `docs/evidence/backend-quality/` records both runs.
  - [ ] `arm64-compile-latency` Report compile latency by pass on both backends
    - The measurement reports compile latency per function and per machine instruction, split by pass, for both backends, and each backend's total stays at or below 6 µs per machine instruction on the machine it was measured on.
