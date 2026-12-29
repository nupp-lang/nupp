---
category: Compiler
---

# Arm64 owned backend

The owned backend's two targets become two directories that implement one
`Backend` record, and the arm64 one is held to `clang -O2` on the same graph,
as the [x86-64 backend](../../done/compiler/owned-backend-x86-64.md#tasks)
already is. It supports phase 4 of the
[core rewrite](../planning/rewrite-core.md#phases), beside the
[ahead-of-time optimizer](optimizing-tier.md#design), and it builds what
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
- R3. Select every operation or call a typed, precompiled runtime helper.
  A missing implementation fails the build. No path enters a VM.

- R4. Moving the x86-64 backend changes none of its output.
- R5. Arm64 code calls C by the platform's convention on Linux, macOS and
  Windows on Arm.
- R6. The loops the x86-64 backend's `clang-comparison` times also run on arm64,
  so its code can be compared with the pinned `clang -O2` on the same graph.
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
| `registers` | Banks, reserved and available registers, the Nupp convention and each platform's C convention |
| `select` | One selection function per graph operation family, in a table indexed by the family's constant |
| `allocate` | The allocator's `allocate.Target` and the allocator to run |
| `encode` | Machine IR to bytes and relocations |
| `write` | Relocatable code and data, symbols, resume entries and assembler input for the platform linker |
| `runtime` | The runtime's own functions, selected with every relocation they have and written as assembler text |
| `guest` | Linking and entering images of runtime functions with no C code around them, or nil where the bridge's C code enters them |

The build can use the platform assembler and linker to package code
and data. A running application never invokes the writer.

### Layout

| Directory | Holds |
| --- | --- |
| `src/nupp/compiler/backend/` | The record, the list, the machine IR, the lowering from graph to machine IR, the allocator and its checker, the literal reader and the oracle |
| `src/nupp/compiler/backend/arm64/` | The arm64 target, selection split by operation family into files under a thousand lines, the encoder and veneer placement |
| `src/nupp/compiler/backend/x64/` | The x86-64 target, selection, scalar and conversion forms, the encoder and the System V and Win64 C boundaries |

`src/nupp/compiler/s0/` is gone. Callers in `pe/` and `core/` reach a target only
through the list. What `core/` kept that wrote arm64 words, the runtime linker and
the entries of guests, audits and test units, is in `backend/arm64/`.

### Selection and the handler call

For each operation family the backend provides selection rules or a
typed helper with an explicit calling convention. Include vector tails,
failure edges, ownership transfers, suspension and resume. Check
coverage against the IR declarations on both targets. Link the helper
without interpreter dispatch or canonical VM slots. A helper that can
suspend needs the same continuation contract as any other function.

### Conventions

Lower ordinary calls using typed arguments, result destinations and
the runtime context they require. Reserve registers for actual platform
and runtime needs. A native function has no permanent dispatch table.
Keep `x18` free on Apple and Windows. Follow the C ABI at foreign calls.

| Platform | Differences the C boundary handles |
| --- | --- |
| Linux arm64 | AAPCS64 |
| macOS arm64 | The caller extends arguments narrower than 32 bits, declared arguments on the stack take their own size, and variadic arguments go on the stack |
| Windows on Arm | `x18` holds the thread block, and a variadic function's float arguments, declared ones too, travel in integer registers |

All three preserve only the low 64 bits of `v8` to `v15`. Build each
artifact for its target ABI. Only the logical program is portable.

### Measurement

`NUPP_PE_MEASURE=1 ./bin/nupp test --fresh --case=pegraphstagetest/test_measure`
times `toggle`, `moves`, `branchy`, `sum`, `sums`, `cells` and `wsum` through
the owned backend and the pinned clang on the same graph, as the x86-64
backend's `clang-comparison` does. Matching clang on each loop, and at most 6 µs
of compile time per machine instruction, are eventual targets.
[Performance tuning](../performance/performance-tuning.md#tasks) records both,
and extends the comparison to the gate fixtures' hot functions. No task here
waits on them.

### Rejected alternatives

- **Selecting a backend at run time through a table.** It puts a dynamic
  lookup on every lowered instruction, which the compiler cannot see through.
- **A target-independent selector with per-target patterns.** Each target's
  machine-level work (immediates, fused compares, addressing) is where its
  speed comes from, and a shared matcher would carry both targets' cases.


<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_arm64_record["arm64-record Put both backends behind the Backend record"]
    arm64_ir_entry["arm64-ir-entry Check selection from portable IR"]
    arm64_backend_record["arm64-backend-record Define the Backend record and the backend list (R1)"]
    arm64_directory["arm64-directory Move the arm64 backend into its own directory (R1, R2)"]
    arm64_x64_moved["arm64-x64-moved Move the x86-64 backend onto the same record (R2, R4)"]
    arm64_completeness["arm64-completeness Test that every backend covers every graph operation (R3)"]
  end
  subgraph phase_arm64_conventions["arm64-conventions Call C by each arm64 platform's convention"]
    arm64_c_boundary["arm64-c-boundary Follow the Linux, Apple and Windows on Arm C conventions (R5)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  arm64_ir_entry --> arm64_backend_record
  arm64_backend_record --> arm64_directory
  arm64_directory --> arm64_x64_moved
  arm64_x64_moved --> arm64_completeness
  arm64_completeness --> arm64_c_boundary
  spec_core_interpreter --> arm64_ir_entry
```
<!-- /task-graph -->

## Tasks

- [ ] `arm64-record` Put both backends behind the `Backend` record (**PHASE**)
  - [ ] `arm64-ir-entry` Check selection from portable IR
    - Depends on spec: `core-interpreter`
    - Compile identical typed inputs on both targets. Check checked arithmetic, aggregate returns, vector tails, foreign calls and resume entries. No runtime compiler is linked. Force the helper path and run it without the interpreter. Remove the helper and verify that the build fails.

  - [x] `arm64-backend-record` Define the `Backend` record and the backend list (R1)
    - `src/nupp/compiler/backend/backend.nupp` declares the record's six fields and `list.nupp` lists the backends the build includes as a constant, and an in-process test lowers one graph through each listed backend by the record alone.
  - [x] `arm64-directory` Move the arm64 backend into its own directory (R1, R2)
    - `src/nupp/compiler/backend/arm64/` implements the record with no file over a thousand lines, the shared modules are in `src/nupp/compiler/backend/`, and `s0arm64test`, `s0selectiontest` and `nativegraphcontracttest` pass with the assembler cases' golden data unchanged.
  - [x] `arm64-x64-moved` Move the x86-64 backend onto the same record (R2, R4)
    - `src/nupp/compiler/backend/x64/` implements the record, every x86-64 golden encoding and the System V and Win64 boundary tests pass byte for byte, `src/nupp/compiler/s0/` is gone, and no module outside `src/nupp/compiler/backend/` requires a target's modules.
  - [x] `arm64-completeness` Test that every backend covers every graph operation (R3)
    - A test fails when a listed backend has neither a selection nor a handler call for a graph operation family, a fixture backend that drops one fails it, and a fixture backend that leaves a family to the handler call passes it and runs that family's conformance cases to the interpreter's results.
- [x] `arm64-conventions` Call C by each arm64 platform's convention (**PHASE**)
  - [x] `arm64-c-boundary` Follow the Linux, Apple and Windows on Arm C conventions (R5)
    - An in-process ABI test calls a C function of each signature class, with narrow, variadic and float arguments, from compiled code on Linux arm64, macOS arm64 and Windows on Arm, and every argument and result arrives as C sent it.
