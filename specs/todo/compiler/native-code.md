---
category: Compiler
---

# Native code

Nupp has one interpreter, one typed IR that all native code is written from, and
no collector and no JIT:

```text
Nupp source
  incremental query engine
  type and ownership analysis
  typed Nupp IR
    LLVM IR, compiled by clang    native executables, libraries and WebAssembly
    Nupp's own lowering, later    native code from a fast build, without clang
    typed bytecode, interpreted   dynamic code, plugins and comptime
```

This spec designs that path: the typed IR every output is written from, how it
carries ownership and suspension, how LLVM IR is written from it, and how Nupp's
own lowering follows and is checked against LLVM's. It also describes the native
code release builds make until LLVM does, and deletes what is left of the untyped
core.

## Requirements

- R1. No machine code is made while a program runs. Plugins, loaded chunks and
  every other piece of run-time code run in the interpreter, which stays for
  good. A stencil JIT is considered again only when a profile of real plugins
  calls for one.
- R2. Native code comes first from LLVM IR that Nupp writes and clang compiles. No
  Rust is involved.
- R3. Native code works with snapshots, suspension and inferred ownership,
  settled in Nupp's own IR before anything is lowered to machine code. The IR
  names nothing of LLVM's, so any lowering can be written from it.
- R4. Nupp's own backend stays, as the fast way to build. It makes release code
  until LLVM is shown to do so with snapshots, and gets fixes meanwhile and no new
  work. Then it is given a lowering from the typed IR, which is checked against
  LLVM's on the same functions.
- R5. The pinned seed's image format loads until the pin moves past it.
- R6. A development build never waits for clang. Its code runs in the
  interpreter.
- R7. A task saved in native code goes on in the interpreter, and one saved in
  the interpreter goes on in native code, on any supported processor.
- R8. The same sources and the same clang give the same bytes, whatever the
  number of threads.

What the compiler stops investing in is speculation, tiers, garbage collection and
Lua compatibility. This spec deletes nothing for the last of these. Register
allocation and instruction selection wait for [Nupp's own
lowering](#nupps-own-lowering).

## Design

### The typed IR

The checker's result is built into a graph already
([`vm/graph.nupp`](../../../src/nupp/compiler/vm/graph.nupp), written by
[`vm/programgraph.nupp`](../../../src/nupp/compiler/vm/programgraph.nupp)):
closed blocks in SSA form, from which the bytecode is derived. Release code
doesn't use it. It builds a second graph from the bytecode, after the types and
the ownership plan have been turned into slots and opcodes.

The first graph becomes the typed IR, and every output is written from it:

- **Exact types.** Each value has its Nupp type's layout: a sized integer or
  float, a vector, a boolean, a reference to a record, list or string, a
  function, an unboxed struct, or a tagged word for `any`. A class of register
  is an output's choice, made later.
- **Nupp's operations.** `add.i64.checked`, `list.get`, `field.load`,
  `call.interface` and `poll` are operations. How an object is laid out in
  memory, how a failure is returned and which registers are used aren't in it.
- **Every way out is an edge.** An operation that can raise has an edge for it,
  and so do cancellation and suspension, so cleanup is never implied.
- **Flat.** A function is columns of integers, as
  [`vm/graphflat.nupp`](../../../src/nupp/compiler/vm/graphflat.nupp) is, held in
  the arena of the query that made it and freed with it.
- **Verified.** One verifier checks types, that each value is defined where it
  is read, and the ownership rules below, before any output runs.

It is never written to disk. What the build keeps is the two outputs: bytecode,
and object code under the digest of the LLVM IR it came from.

### Ownership in the IR

The analyses infer who owns each value. The IR says what follows from it, so
no output works anything out again:

| Operation | Meaning |
| --- | --- |
| `claim v` | Adds a claim on `v`'s owner |
| `release v` | Ends one. The last one drops the object |
| `move v` | Passes the obligation on. `v` can't be read afterward, and no count changes |
| `take place` | Reads a slot that holds a claim, leaves nil there and passes the claim to the reader. No count changes |
| `replace place, v` | Stores `v` in a slot that holds a claim: it claims `v`, writes the slot, then releases what was there |
| `store place, v` | Writes a slot that holds no claim, such as a reference to an object of the same owner |
| `region.open`, `region.close` | Starts and ends storage that is freed at once |
| `new.in owner` | Allocates in a frame, a region, the caller's result or an owner. A reference inside one owner has no count |
| `weak.load place` | Gives the object, or nil after its last release |
| `weak.store place, v` | Calls the runtime, which drops the old value's link to the slot, stores `v` without a claim and links it, so `v`'s last release empties the slot |

Each edge that leaves a scope has a drop list: the values it releases and the
regions it closes, in order. That covers falling out of a block, `break`,
`return`, an error, a cancellation and a suspended task that is dropped.

The IR marks which fields and elements of a type hold claims. Dropping an object
releases exactly those and removes the links of its weak ones. A release can run
a cleanup that reads the slot being replaced, which is why `replace` writes the
new value first.

The verifier follows every path. A value with an obligation is moved or released
once on each, a borrow doesn't outlive its owner, and a call's arguments are
borrowed unless the callee's parameter is marked `takes`, whose move happens as
the call starts. A result is owned by the caller. A callee nobody knows borrows
its arguments and gives an owned result.

An owner can be alive while its slot has changed. So a value borrowed from a slot
that can be replaced isn't used after a call or a release that could replace or
free it. The code claims it first.

Pairs of `claim` and `release` that nothing can observe are removed in the IR,
once, for every output. Where the runtime frees an object in steps, the steps run
at the same operations in each, so a replay sees the same thing.

### Suspension

Suspension stays invisible in the source. The checker already infers which
functions may suspend, and only those are changed. `suspend` in this section
includes a wait, a `yield`, a poll with a request waiting and the taking of a
snapshot, so a function that can't suspend can keep its values anywhere: nothing
looks at its frame. A request that arrives while one runs waits until it
returns.

A pass over the IR makes each function that may suspend resumable, before
any output is written:

1. It numbers the function's suspension points: each wait, and each call of a
   function that may suspend.
2. At each it lists the values that are read later, with their types, and the
   drop list that is still owed.
3. It gives the function a second entry that takes a saved frame, loads the
   values of the point it names and goes on there.

In native code, a call that may suspend returns a flag. When it isn't set, the
caller goes on, so a call that doesn't suspend costs one test and saves nothing.
When it is set, the caller saves the values of that point in a frame on the
task's stack, links it to the one its callee saved, and returns the flag too. The
native stack is empty when the last one has returned. To go on, the runtime
calls the second entry of the innermost frame, and gives its result to the next.

```text
running                     suspended                     going on
main -> load -> read        task's stack:                 read(frame) -> result
values in registers         main #2 <- load #1 <- read #4 load(frame, result) -> result
                                                          main(frame, result)
```

- **One saved frame.** It holds the function's identity, the point's number, the
  values with a bit for each reference, and what is still to be dropped. The
  interpreter writes and reads the same frame, by a table that says which slot
  holds each value. That is what makes R7 hold, and it replaces a bytecode
  position as what a snapshot records.
- **No addresses.** Functions are saved by identity and references by object, as
  [snapshots](../../design/planning/rewrite-core/placement-and-collector.md#snapshots-and-rewind)
  say.
- **Recording history.** A build that asks for it marks the snapshot card beside
  each store, so a game that rewinds stays in native code. In a build that
  doesn't, a program that starts recording goes on in the interpreter.
- **Dropping a suspended task** runs each saved frame's drop list, innermost
  first.
- **Wasm** needs nothing more, since nothing switches stacks.
- **C.** A task can't be suspended past a C function that called back into Nupp,
  as today.
- **Breakpoints and hot reload.** A function that changed or has a breakpoint
  is called through the interpreter from its next call on. A frame already in
  native code finishes there, or goes on in the interpreter from its next
  suspension.

### Writing LLVM IR

The IR is written straight to LLVM's text, one `.ll` file for each Nupp module,
and `clang -c` compiles it. There is no second layer of Nupp's own over LLVM,
and nothing links LLVM into the compiler.

Nupp's own abstraction is the typed IR. It has to exist, because LLVM expresses
neither ownership nor a frame that can be saved, and because bytecode is written
from it too. A layer between it and LLVM would describe the same types and blocks
a third time. Another target that isn't LLVM would start from the typed IR.

Text costs little. The C of the whole runtime, 2,308 functions, was turned into
unoptimized LLVM IR: 625,605 lines in 126 files, 24 MB, against 4.7 MB of
bitcode. On one cloud machine with LLVM 18:

| Step | CPU time |
| --- | ---: |
| Start the tool 126 times | 0.6 s |
| Read the bitcode | 0.6 s more |
| Read the text | 0.9 s more |
| Compile the text with `clang -O2` | 12.3 s in all |

Text costs 0.3 s over bitcode, about 2% of compiling it. It can be read, compared
and given to any LLVM tool, and its format changes less than bitcode's. This
doesn't count the time Nupp takes to write it, which `native-llvm-scalars`
measures. Bitcode is worth another look only if that shows up in a profile.

What a function becomes:

- Parameters and results are LLVM scalars, vectors and pointers. A function that
  can raise or suspend also returns a status, and its caller branches to the
  edge that status names. No native unwinding is used.
- Checked arithmetic uses LLVM's overflow intrinsics. No fast-math flag is set
  and nothing is contracted, so floats answer as the interpreter's do.
- Runtime functions are declared as C sees them and called directly.
- A function value names a function by its identity. A table gives its native
  entry, or the one that starts the interpreter.
- Facts the checker has proved go along as attributes and metadata: a pointer
  that isn't nil, a parameter nothing else reaches, a range, a read of memory
  that stays the same.
- Line tables are LLVM's debug metadata, so native debuggers and `perf` work.

The old LLVM backend, last at commit 2a91ae86f, gives a start:
its `builder`, `text`, `types`, `dwarf` and `simd/*` only write LLVM's syntax.
The rest of it compiled another IR for another runtime, through a Rust crate,
and doesn't come back.

### Building

- **The unit is a module.** Starting clang takes about 15 ms, too long for each
  function and short for each file. The object is kept under the digest of
  the `.ll` text, clang's version, the target and the flags.
- **Inlining across modules** is decided by Nupp. A small function another module
  calls is written into the caller's file as `available_externally`, so an edit
  to it changes the digest of the files that hold it and no others. No link-time
  optimization is used at first, since it would redo the program for each edit.
- **Linking.** The objects are linked with the runtime by clang, with a table
  from each function's identity to its entries. The bytecode stays in the image
  for plugins, debugging and frames saved elsewhere.
- **clang.** `scripts/toolchain.pins` names the version that releases use.
  `nupp build` uses the clang on `PATH` or named by `CC`, and says which version
  it needs when that one is too old.
- **WebAssembly** is the same file with another target triple.

### When LLVM is proven

Release builds go through LLVM once all of these hold:

| What | Shown by |
| --- | --- |
| Correct | The conformance suite and the compiler's own suites pass in native code on every platform |
| Fast enough to build | A release build after a body edit is as quick as with Nupp's own backend, on both gate machines, the time of a cold one is recorded beside it, and a development build doesn't start clang |
| Snapshots | Tasks saved at every suspension point of the conformance programs go on in the other output, on both processors, and give the same results |
| Speed | No gate fixture is slower than with Nupp's own backend |

### Nupp's own lowering

clang's time is most of a cold native build: compiling 916 of the compiler's
functions took it about 200 seconds of processor time, and writing their LLVM IR
took 57. So once LLVM works, `compiler/backend` is given a second way in, from the
typed IR, to make native code quickly and without clang.

- **It aims at build time.** It selects instructions in one pass and allocates
  registers in one more. What the typed IR has already settled, such as types,
  claims and removed checks, isn't worked out again, and no other optimization is
  added until a measurement asks for it.
- **It is interchangeable with LLVM's.** Both follow the same calling convention
  between Nupp functions and save the same frames, so a program can link functions
  from both, and a task saved in one goes on in the other.
- **LLVM's code is what it is checked against.** One check compiles the same
  functions both ways and runs both on the same inputs, for random graphs, the
  conformance programs and the compiler itself. Results, float bits, errors, claims
  and saved frames must be the same. It also records each function's time and size
  in both, which says where the lowering is worth improving.

Release builds stay on LLVM. Whether Nupp's own lowering takes over from it is
decided from those measurements.

### What makes native code today

A build with `NUPP_CORE_RELEASE=1` compiles each typed function of a program
from its bytecode, with types as the only facts, and keeps the code in the
image beside the bytecode (`src/nupp/core/native/`). The code guesses at
nothing, so it has no guards and is never made again while the program runs.
[Ahead-of-time code](#ahead-of-time-code) says how the image holds it.

The C runtime is generated by `compiler/cemit` and compiled by clang, apart
from the opt-in runtime that `NUPP_CORE_OWNED=1` builds with the same backend.

### Builder functions

The generator compiles each handler a second time into a builder, as
[builder functions](../../design/planning/rewrite-core/handlers-and-staging.md#builder-functions)
says. Building a graph is one walk over a function's bytecode that calls each
instruction's builder. A call into the runtime module is opaque to a builder
and becomes a call node, so slow paths are never inlined. A slot operand is an
SSA variable while building, and the frame is written back only at an exit, a
safepoint or a call that reads it.

### Leaving compiled code

The canonical frame, the one the interpreter uses, is the only thing compiled
code hands over. Code leaves at these places and no others:

| Where | What the frame holds | What happens next |
| --- | --- | --- |
| A check that raises, such as an overflow | Every slot, written in the block that raises | The error is raised there |
| A call, or a runtime function that may call, allocate or raise | Every slot, written ahead of it | It returns by dispatch to the instruction that waits on it, or lands its error there |
| A poll that has something to do | Every slot, written in the block that serves the request | As for a call |

- **What runs again.** Nothing. An instruction that has stored, called or
  allocated raises where it stands, so no store or call is repeated.
- **Where it goes on.** In the function's code when it has some that can be
  entered at the instruction, and otherwise in the interpreter. A function with
  a breakpoint loses its code, and so does every function once stores mark
  snapshot cards.
- **Dead slots.** A slot no path reads again needs no value. Liveness over the
  bytecode says which, and what a capture reads there.
- **Budgets.** Code charges where the bytecode does, at calls and polls, and an
  inlined call still charges.

### Inlining

A typed call names its function, and a small one is built into its caller
(`core/optimize/inline.nupp`). Ahead of each copy, one test holds the closure's
identity, the body the function has now, the breakpoints, the budget and the
room for its frames. Where it fails, the ordinary call is made.

### Checking compiled code

The interpreter is the reference. A checker verifies the code of each function
the backend compiles. It may refuse correct code, and it never accepts a fact it
cannot derive again. A function it refuses stays bytecode, and the build counts
it.

| Checks | By |
| --- | --- |
| Register allocation | `backend/allocationcheck.nupp`, which replays an allocation and proves that each use and edge reads the value it names |
| Safepoints | `core/optimize/safepoints.nupp`: every reference live across a recoverable call is in a slot of the frame there |
| Removed bounds checks | `core/optimize/boundscheck.nupp`, which derives each cited fact again from the final graph |

### Ahead-of-time code

The code is one piece that holds no address: a function reads where its
bytecode is from its frame, leaves the byte of the instruction it stops at, and
calls the runtime through a table of addresses at the piece's end. The image's
[native code section](../../design/planning/rewrite-core/typed-bytecode.md#image-format)
says by function id where each function's code is, and names its machine, the
version of its backend and the digest of its runtime. Where any of them is
another, the bytecode runs. The section of a chunk `load` read never runs.

The runtime maps the piece once, fills in the addresses and notes where each
function's code is. Where executable mappings are denied, as on consoles and iOS,
the build writes the same piece as assembler data for the platform linker.
`NUPP_CORE_MAP_CODE=deny` denies them for a test.

A build keeps each function's code by the digest of its bytecode and of the
functions that may be built into it, so the next compiles only what changed.

### Deleted

`native-old-core` deletes:

- `vm/corebytecode.nupp`'s untyped instruction shapes, those in
  `runtime/core/chunkopcodes.nupp` and `chunkadmission.nupp`, and the untyped
  image decoder;
- `runtime/core/gueststep.nupp`, the guest operations only it calls,
  and `pe/handlers.nupp`'s derivation of handlers from it;
- the per-construct rules of `pe/evaluate.nupp`, the core form
  (`pe/coreform.nupp`, `pe/coreformtypes.nupp`), `pe/policy.nupp` and
  `pe/route.nupp`.

### Rejected alternatives

- **A JIT.** Nupp was given two: stencils stitched on a hot call and an
  optimizing tier behind them. On whole programs stencils gained about 5%, and
  both needed profiles, guards, recovery and code publication on five platforms.
  Native code made ahead of time needs none of it.
- **Nupp's own lowering first.** Matching the speed of clang's code takes an
  optimizer that is years of work. LLVM gives that code now, and something to check
  Nupp's own against.
- **LLVM IR from the bytecode**, as Nupp's own backend does it. The bytecode has
  already dropped exact types and chosen slots, and a graph would be built twice.
- **LLVM's coroutines** (`llvm.coro.*`). LLVM chooses what is in the frame and
  where, after optimizing, so no other build, processor or interpreter could read
  it.
- **Saving the native stack**, by copying or switching it. It holds addresses and
  registers of one processor and one build.
- **Writing C**, as `compiler/cemit` does for the runtime. C has no overflow
  check, tail call or vector operation that every compiler reads the same way,
  and can't be told what the checker has proved.
- **Linking LLVM into the compiler.** It would save starting clang, and cost a
  large pinned C++ library on every platform.
- **Compiling the typed IR to disk** to pass it between processes. The compiler
  works in one process, and its outputs are smaller to keep.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_native_ir["native-ir Make the graph the typed IR"]
    native_ir_types["native-ir-types Give each value its exact type"]
    native_ir_ownership["native-ir-ownership Write ownership as operations and drop lists (R3)"]
    native_ir_resumable["native-ir-resumable Make functions that may suspend resumable in the IR (R3)"]
  end
  subgraph phase_native_llvm["native-llvm Write LLVM IR"]
    native_llvm_scalars["native-llvm-scalars Compile functions of numbers and structs through clang (R2)"]
    native_llvm_references["native-llvm-references Compile records, lists, strings and any"]
    native_llvm_calls["native-llvm-calls Compile calls of every kind"]
    native_llvm_suspend["native-llvm-suspend Compile functions that may suspend (R7)"]
    native_llvm_history["native-llvm-history Mark snapshot cards in native code (R3)"]
    native_llvm_simd["native-llvm-simd Compile explicit nupp.simd values to vector instructions"]
  end
  subgraph phase_native_builds["native-builds Build whole programs with clang"]
    native_builds_reuse["native-builds-reuse Rebuild only the modules whose IR changed (R8)"]
    native_builds_link["native-builds-link Link executables and libraries on every platform"]
    native_builds_development["native-builds-development Keep clang out of development builds (R6)"]
    native_builds_wasm["native-builds-wasm Build a program for WebAssembly"]
  end
  subgraph phase_native_proven["native-proven Prove LLVM and build releases with it"]
    native_proven_measured["native-proven-measured Measure what [When LLVM is proven](#when-llvm-is-proven) asks for (R4)"]
    native_proven_release["native-proven-release Make release code through LLVM (R4)"]
  end
  subgraph phase_native_old_core["native-old-core Delete what is left of the untyped core"]
    native_delete_untyped["native-delete-untyped Delete the untyped bytecode (R5)"]
    native_delete_gueststep["native-delete-gueststep Delete the gueststep handlers and what compiles them"]
    native_delete_route["native-delete-route Delete the core-form route"]
  end
  subgraph phase_native_own["native-own Lower the typed IR without LLVM"]
    native_own_lowering["native-own-lowering Lower the typed IR with Nupp's own backend (R4)"]
    native_own_checked["native-own-checked Check Nupp's lowering against LLVM's (R4)"]
    native_own_bytecode["native-own-bytecode Delete the backend's way in from the bytecode"]
  end
  native_ir_types --> native_ir_ownership
  native_ir_ownership --> native_ir_resumable
  native_ir_resumable --> native_llvm_scalars
  native_llvm_scalars --> native_llvm_references
  native_llvm_references --> native_llvm_calls
  native_llvm_calls --> native_llvm_suspend
  native_llvm_suspend --> native_llvm_history
  native_llvm_history --> native_llvm_simd
  native_llvm_simd --> native_builds_reuse
  native_builds_reuse --> native_builds_link
  native_builds_link --> native_builds_development
  native_builds_development --> native_builds_wasm
  native_builds_wasm --> native_proven_measured
  native_proven_measured --> native_proven_release
  native_proven_release --> native_delete_untyped
  native_delete_untyped --> native_delete_gueststep
  native_delete_gueststep --> native_delete_route
  native_delete_route --> native_own_lowering
  native_own_lowering --> native_own_checked
  native_own_checked --> native_own_bytecode
```
<!-- /task-graph -->

## Tasks

- [ ] `native-ir` Make the graph the typed IR (**PHASE**)
  - [ ] `native-ir-types` Give each value its exact type
    - The verifier refuses a value read under another type, and the bytecode of every conformance program is the same bytes as before.
  - [ ] `native-ir-ownership` Write ownership as operations and drop lists (R3)
    - The IR has every operation in [Ownership in the IR](#ownership-in-the-ir), and each edge out of a scope has its drop list.
    - The verifier refuses a value released twice, one never released, a read after a move, a borrow kept past its owner or past a call that could replace its slot, a plain store to a slot that holds a claim, and an error path without its drops, each in an in-process test.
    - The bytecode's claims and releases are written from these operations alone.
  - [ ] `native-ir-resumable` Make functions that may suspend resumable in the IR (R3)
    - Door: one-way: a saved frame names a suspension point and typed values in place of a bytecode position. Images and snapshots in the old form still load.
    - The interpreter saves and restores every task through the new frame, and the snapshot, replay and reload suites pass.
    - A task dropped at each suspension point of a fixture with regions, claims and cleanups releases each once.
- [ ] `native-llvm` Write LLVM IR (**PHASE**)
  - [ ] `native-llvm-scalars` Compile functions of numbers and structs through clang (R2)
    - `NUPP_NATIVE=llvm` with `NUPP_CORE_RELEASE=1` writes one `.ll` file for each module, `clang -c` compiles it and the program runs, with no Rust and no LLVM library in the compiler.
    - Every arithmetic, conversion, comparison and loop case of the conformance suite gives the interpreter's answer, overflow and float bits included.
    - The PR records how long writing the text takes beside the time clang takes.
  - [ ] `native-llvm-references` Compile records, lists, strings and `any`
    - The conformance cases that allocate, index and raise pass, and a test counts the same claims and releases as the interpreter's.
  - [ ] `native-llvm-calls` Compile calls of every kind
    - Direct, imported, interface and C calls and calls of function values pass between native code and the interpreter in both directions, with errors and cleanups.
  - [ ] `native-llvm-suspend` Compile functions that may suspend (R7)
    - A task saved at each suspension point of the conformance programs goes on in the other output, on both processors, with the same result.
    - A call that may suspend and doesn't saves nothing, shown by the machine code of a fixture.
  - [ ] `native-llvm-history` Mark snapshot cards in native code (R3)
    - A program built to record history gives the same captures and rewinds in native code as in the interpreter, and one built without it has no mark in its machine code.
  - [ ] `native-llvm-simd` Compile explicit `nupp.simd` values to vector instructions
    - Each public element and species gives the scalar lane runtime's bits.
- [ ] `native-builds` Build whole programs with clang (**PHASE**)
  - [ ] `native-builds-reuse` Rebuild only the modules whose IR changed (R8)
    - A body edit compiles that module and the ones that hold a copy of the function, and two builds at different thread counts give the same bytes.
  - [ ] `native-builds-link` Link executables and libraries on every platform
    - Every platform the seed is published for builds and runs the conformance suite in native code, linked with no executable mapping made at run time.
  - [ ] `native-builds-development` Keep clang out of development builds (R6)
    - `nupp run`, `nupp test` and a build without release code finish with no clang on the machine.
  - [ ] `native-builds-wasm` Build a program for WebAssembly
    - The conformance programs that need no native library pass in a Wasm host, suspension included.
- [ ] `native-proven` Prove LLVM and build releases with it (**PHASE**)
  - [ ] `native-proven-measured` Measure what [When LLVM is proven](#when-llvm-is-proven) asks for (R4)
    - The PR records each row on both gate machines, beside Nupp's own backend at the same commit.
  - [ ] `native-proven-release` Make release code through LLVM (R4)
    - `NUPP_CORE_RELEASE=1` means LLVM, `NUPP_NATIVE=own` still builds with Nupp's own backend, and `nupp fixpoint --runtime core` passes.
- [ ] `native-old-core` Delete what is left of the untyped core (**PHASE**)
  - [ ] `native-delete-untyped` Delete the untyped bytecode (R5)
    - Door: one-way: the runtime stops loading images in the untyped format.
    - The untyped shapes and the untyped image decoder are gone, loading an untyped image is refused with its format named, and `nupp fixpoint --runtime core` passes.
  - [ ] `native-delete-gueststep` Delete the `gueststep` handlers and what compiles them
    - `runtime/core/gueststep.nupp`, the guest operations only it calls and `pe/handlers.nupp`'s derivation from `step` are gone, and `nupp fixpoint --runtime core` passes.
  - [ ] `native-delete-route` Delete the core-form route
    - `pe/evaluate.nupp`'s per-construct rules, the core form, `pe/policy.nupp` and `pe/route.nupp` are gone, and the conformance suite and `nupp fixpoint --runtime core` pass.
- [ ] `native-own` Lower the typed IR without LLVM (**PHASE**)
  - [ ] `native-own-lowering` Lower the typed IR with Nupp's own backend (R4)
    - `NUPP_NATIVE=own` compiles the typed IR for x86-64 and arm64 with no clang on the machine, and the conformance suite passes with it.
    - The PR records the processor time and peak memory of a cold build and of one after a body edit, beside clang's.
  - [ ] `native-own-checked` Check Nupp's lowering against LLVM's (R4)
    - A nightly check compiles the same functions both ways and compares results, float bits, errors, claims and saved frames, for random graphs, the conformance programs and the compiler. An injected fault in either lowering fails it.
    - It records each function's time and size in both.
  - [ ] `native-own-bytecode` Delete the backend's way in from the bytecode
    - `core/optimize`, the generated builders and what only they use are gone, and `nupp fixpoint --runtime core` passes.
