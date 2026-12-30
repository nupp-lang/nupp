---
category: Compiler
---

# Execution migration

Move the self-hosted compiler and runtime to portable IR and native builds.
Remove all runtime code generation, including stencil stitching.

```text
pinned seed -> compiler with both readers -> portable seed -> native compiler
```

## Requirements

- Keep the pinned compiler usable at each step.
- Choose the public wire layout from measured workloads before publishing
  the first portable seed.
- Remove the JIT, legacy producers and their development build options.
- Support an interpreter-free native executable and an optional IR host.
- Keep old readers for as long as a supported seed or image requires them.

## Design

### Migration

The [native backend](native-code.md) builds the compiler and the server.
Use the current decoder to bootstrap a compiler that can read the new
format. Publish and verify a successor seed before changing syntax used
by the compiler itself. A program built without interpreter support must
still restore compatible native continuations.

Use the [reader's provisional registry](core-interpreter.md#measurement)
through native bring-up. Run the [layout benchmarks][layout] before
publishing the registry. This lets the production paths inform the
decision without requiring support for several public encodings.

[layout]: ../../design/compiler/portable-ir-layout.md#choosing-the-layout

### Debugging

Replace runtime patching and speculative exits with source mappings and
explicit logical stops. An externally built replacement has to satisfy
the same version and ownership contracts as the code it replaces.

### The speedup gate

Measure time to runnable output and cold and warm plugin calls directly.
Retire the stencil speedup gate. No new path generates executable memory
while the program runs. The checked tasks below identify existing code
and tests that the migration must account for.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_stencil_library["stencil-library Generate stencils from the handlers"]
    stencil_render["stencil-render Render specialized handler graphs to C under src/ (R2)"]
    stencil_specialize["stencil-specialize Specialize each handler on its operand locations (R1, R3)"]
    stencil_objects["stencil-objects Read clang's relocatable ELF objects (R2)"]
    stencil_tables["stencil-tables Write the stencil tables with the pinned clang (R1, R2)"]
  end
  subgraph phase_stencil_run["stencil-run Remove runtime compilation"]
    execution_no_jit["execution-no-jit Remove compilation on call and hot back edges"]
    stencil_stitcher["stencil-stitcher Stitch a function from its stencils (R3, R4)"]
    stencil_shims["stencil-shims Call the runtime from stencils through per-system shims (R5)"]
    stencil_first_call["stencil-first-call Stitch run-time code on first call (R7)"]
    stencil_transfer["stencil-transfer Move between the interpreter and stitched code by a jump (R4)"]
    stencil_hot_functions["stencil-hot-functions Stitch only hot functions, into shared pages, in the compiler too (R7)"]
    stencil_stay["stencil-stay Stay in stitched code across calls and what has no stencil (R7)"]
    stencil_debug["stencil-debug Map breakpoints and publish code to perf (R8)"]
  end
  subgraph phase_stencil_self_host["stencil-self-host Bootstrap portable images"]
    execution_layout["execution-layout Choose the portable wire layout"]
    execution_seed["execution-seed Publish a compatible seed"]
    execution_default["execution-default Switch both build profiles"]
  end
  subgraph phase_stencil_deletions["stencil-deletions Remove duplicate formats"]
    execution_delete_vm["execution-delete-vm Retire bytecode generation"]
    stencil_speedup_gate["stencil-speedup-gate Add the stencil speedup gate (R9)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  spec_native_code[["spec native-code"]]
  stencil_render --> stencil_specialize
  stencil_specialize --> stencil_objects
  stencil_objects --> stencil_tables
  stencil_tables --> execution_no_jit
  execution_no_jit --> stencil_stitcher
  stencil_stitcher --> stencil_shims
  stencil_shims --> stencil_first_call
  stencil_first_call --> stencil_transfer
  stencil_transfer --> stencil_hot_functions
  stencil_hot_functions --> stencil_stay
  stencil_stay --> stencil_debug
  stencil_debug --> execution_layout
  execution_layout --> execution_seed
  execution_seed --> execution_default
  execution_default --> execution_delete_vm
  execution_delete_vm --> stencil_speedup_gate
  spec_core_interpreter --> stencil_specialize
  spec_native_code --> execution_no_jit
```
<!-- /task-graph -->

## Tasks

- [x] `stencil-library` Generate stencils from the handlers (**PHASE**)
  - [x] `stencil-render` Render specialized handler graphs to C under `src/` (R2)
    - `src/nupp/core/stencils/render.nupp` renders every graph the clang comparison renders today to the same C text, the comparison uses it, and `tests/compiler/pe/graphc.lua` is gone.
    - The renderer requires nothing under `src/nupp/compiler/cemit/`, which an in-process test checks from its module's requires.
  - [x] `stencil-specialize` Specialize each handler on its operand locations (R1, R3)
    - Depends on spec: `core-interpreter`
    - An in-process test enumerates `opcodes.list` and finds a generic variant for every opcode and no opcode with more than eight variants.
    - The binding-time check refuses a fixture handler that reads a dynamic operand in a static position, with the handler's position.
  - [x] `stencil-objects` Read clang's relocatable ELF objects (R2)
    - In-process tests read checked-in x86-64 and arm64 fixture objects into code bytes and holes, record elidable trailing jumps, and refuse an object with an unlisted relocation type.
  - [x] `stencil-tables` Write the stencil tables with the pinned clang (R1, R2)
    - `nupp task stencils` writes `src/nupp/core/stencils/tables/arm64.nupp` and `x64.nupp`, and running it twice gives byte-identical files.
    - `stencilstest` regenerates both tables with the pinned clang and fails on any byte that differs, and without that clang compares each table's digest with the C the handlers render to.
- [ ] `stencil-run` Remove runtime compilation (**PHASE**)
  - [ ] `execution-no-jit` Remove compilation on call and hot back edges
    - Depends on spec: `native-code`
    - Exercise loaded functions and nested hot loops on a host that denies executable-memory creation. Remove tier workers, entry counters, stitching, speculative exits and JIT flags and tests. Keep ordinary source mapping and polls.
  - [x] `stencil-stitcher` Stitch a function from its stencils (R3, R4)
    - An in-process test stitches a summing loop and finds no frame load or store between its add and compare stencils, a fall-through with no jump, and a flushed entry at every block entry, call and safepoint in its position map.
  - [x] `stencil-shims` Call the runtime from stencils through per-system shims (R5)
    - Allocation slow paths, failures and the dynamic edge reach the runtime from stitched code on Linux, macOS and Windows, each in a bridge contract that `scripts/core-bridge --sanitize --test` runs.
  - [x] `stencil-first-call` Stitch run-time code on first call (R7)
    - With `NUPP_CORE_JIT=1`, an in-process test sees a function's first call stitch it and a hot loop entered in the interpreter continue in stitched code at its header, and without it sees the interpreter run both.
  - [x] `stencil-transfer` Move between the interpreter and stitched code by a jump (R4)
    - An in-process test leaves stitched code for the interpreter at every flushed entry of a fixture function and enters it back at each loop header, and every run returns the interpreter's result with the same frame contents.
  - [x] `stencil-hot-functions` Stitch only hot functions, into shared pages, in the compiler too (R7)
    - In-process tests see a function stitched on the call asked for and 41 functions put in one mapping, and a bridge contract adds code to sealed pages and has every other addition refused.
    - With `NUPP_CORE_JIT=1` the compiler and each of its workers start the stitcher, and without it neither does.
  - [x] `stencil-stay` Stay in stitched code across calls and what has no stencil (R7)
    - In-process tests see 21,891 typed calls and returns go into stitched code from the interpreter fewer than 10,000 times, code go on after an instruction without a stencil, and errors, yields and returns run by the interpreter for stitched code give the interpreter's result.
    - `nupp.core.stitch.service` counts how often a program goes into and out of stitched code, how many instructions it passes there, and what the runtime does for it by opcode.
  - [x] `stencil-debug` Map breakpoints and publish code to perf (R8)
    - Door: one-way: `NUPP_CORE_PERF` is a new environment variable with the values `map` and `jitdump`.
    - An in-process test sets a breakpoint at every position of a fixture function and stops at each in order, and on Linux reads every published function from the perf map and from the jitdump file.
- [ ] `stencil-self-host` Bootstrap portable images (**PHASE**)
  - [ ] `execution-layout` Choose the portable wire layout
    - Door: one-way: portable modules expose stable operation tags, record strides, section framing, version rules and required features to external readers.
    - Compare the control and all candidates on both gate hosts using the [production workloads](../../design/compiler/portable-ir-layout.md#workloads-for-the-production-writer). Publish the harness revision, raw trials, intervals, memory and copy counts, tradeoffs and reasons for the choice. A synthetic scan alone cannot choose the layout.
    - Freeze the chosen registry and golden sections. Require identical canonical bytes across hosts, verified mapped and buffered results, and zero copied payload bytes and zero per-operation allocations on the compatible mapped path. Keep other candidates in the harness only.
  - [ ] `execution-seed` Publish a compatible seed (**MANUAL**)
    - Verify compiler, server and standard library built from the pinned seed. Record the new version and digest for each supported host. Run `nupp fixpoint --runtime core` before and after the pin moves.
  - [ ] `execution-default` Switch both build profiles
    - Fresh and incremental builds use Nupp native lowering. A source plugin requires the optional IR host. A native-only fixture links no interpreter or native code generator.
- [ ] `stencil-deletions` Remove duplicate formats (**PHASE**)
  - [ ] `execution-delete-vm` Retire bytecode generation
    - Remove the old VM encoder, bytecode-to-graph reconstruction, duplicate dispatch and stale gates. Keep readers required by supported images isolated and tested. Update CLI dumps, LSP artifacts, help, fixtures and reference together.
    - Remove the legacy core-form route and generated C for Nupp bodies after verifying compiler, runtime and application builds on both targets. Keep separate foreign and platform support.
    - Inspect packaged images for the absence of a second executable IR. Rebuild the compiler and compare conformance results on both targets.
  - [x] `stencil-speedup-gate` Add the stencil speedup gate (R9)
    - Door: one-way: `stencil-speedup` is a new `bench/gates/run` gate name and a new value in its report schema.
    - `bench/gates/run --gate stencil-speedup` reports the interpreter-to-stencil ratio per AWFY benchmark and by geometric mean with 95% confidence intervals, and `bench/gates/run --schema` names it.
