---
category: Compiler
---

# Stencil tier

Tier 1 runs typed bytecode as machine code copied from stencils: each
handler specialized on its opcode and operand locations, compiled once by
clang, with holes for operands, constants and jump targets. Compiling a
function copies its instructions' stencils and patches the holes. This spec
generates the stencils from the handlers on arm64 and x86-64, runs code
loaded at run time on them, builds dev binaries from them, has the compiler
build itself on the new core, and then deletes the untyped bytecode and the
`gueststep` handlers. It is phase 4 of the
[core rewrite](../planning/rewrite-core.md#phases), and it builds what
[handlers and staging](../../design/planning/rewrite-core/handlers-and-staging.md#stencils),
[typed bytecode](../../design/planning/rewrite-core/typed-bytecode.md) and
the [incremental compiler](../../design/planning/rewrite-core/incremental-compiler.md#compilation-units)
fix for tier 1.

```text
handlers (src/nupp/runtime/typed/handlers/*.nupp)
  specialize       one graph per opcode and operand-location variant
  render           C, one function per variant, holes as extern symbols
  clang            pinned clang -O2, one relocatable ELF object per architecture
  read             code bytes and holes, checked in as stencil tables
typed bytecode
  stitch           copy each instruction's stencil, patch its holes
  publish          dev image code section, or the bridge once a function is hot
```

## Requirements

- R1. Every stencil is derived from the handlers. None is written by hand,
  and generating twice from the same handlers and the same clang gives
  byte-identical tables.
- R2. The pinned clang builds the stencils for arm64 and x86-64 from a C
  rendering of each specialized handler graph. The rendering lives under
  `src/` and uses nothing of generated C (`compiler/cemit/`), which
  optimizing-tier deletes.
- R3. Values stay in registers between stencils through a fixed register
  convention per architecture. An opcode has variants for an operand in a
  register, a slot or a constant, at most eight of them, and a generic
  variant that reads and writes the frame for every other case.
- R4. Stencil boundaries are bytecode boundaries. Tiers 0 and 1 share the
  canonical frame layout, so entering stitched code from the interpreter at a
  loop header, and leaving it at a block entry or safepoint, is a jump.
- R5. Stitched code gives every conformance case the interpreter's result on
  arm64 and x86-64, on Linux, macOS and Windows. The same stencil bytes serve
  every operating system of an architecture.
- R6. A dev build stitches each function at build time, with the function as
  the unit. After a body edit it re-stitches only the functions whose code
  query reran and patches their entries into the image in place.
- R7. With `NUPP_CORE_JIT=1`, a function is stitched once it is called or
  loops often enough, and a hot loop in the interpreter continues in stitched
  code at its header. Without it, the interpreter runs everything, as today.
- R8. A breakpoint maps one to one between a bytecode position and stitched
  code, and on Linux stitched code is published to `perf` as a map or
  jitdump.
- R9. `bench/gates/run --gate stencil-speedup` reports stitched code's speed over
  the generated interpreter's on the AWFY fixtures. At least 2x is an eventual
  target, as is the rebuild gate's number for a dev binary, and no task here
  waits on either.
- R10. The compiler is lowered to typed bytecode and builds itself on the new
  core, and `nupp fixpoint --runtime core` passes with every stage after the
  seed on it.
- R11. The `stencil-deletions` phase deletes the untyped bytecode and the `gueststep`
  handlers, with everything that reads only them.
- R12. Compiler sources, the standard library and the runtime use only what
  the pinned image understands, and the runtime keeps loading the pinned
  image's format until the pin moves past it, as
  [the stage-zero rules](../../../AGENTS.md#the-stage-zero-compiler) say.

## Design

### Baseline

No stencil exists today. Native code for guest programs comes from three
places, all fed by the untyped 16-byte bytecode
([`vm/corebytecode.nupp`](../../../src/nupp/compiler/vm/corebytecode.nupp),
419 lines):

- [`pe/handlers.nupp`](../../../src/nupp/compiler/pe/handlers.nupp), 316
  lines, derives each opcode's handler by evaluating
  [`runtime/core/gueststep.nupp`](../../../src/nupp/runtime/core/gueststep.nupp)'s
  `step`, 2,913 lines, with the opcode byte known. Generated C
  (`cemit/handlergraph.nupp`) or the owned backend (`compiler/backend/`) lowers
  each result to a handler that tail-calls the next through a 256-entry
  table.
- [`pe/tierup.nupp`](../../../src/nupp/compiler/pe/tierup.nupp), 584 lines,
  compiles a hot loop. The runtime asks over the bridge channel
  ([`runtime/core/tiering.nupp`](../../../src/nupp/runtime/core/tiering.nupp),
  254 lines), and `poll` composes the loop's graph through
  [`pe/graphstage.nupp`](../../../src/nupp/compiler/pe/graphstage.nupp)
  (1,005 lines) from a kit of per-opcode graphs (`pe/background.nupp`, 208),
  lowers it with the owned backend and fills pages the bridge mapped.
- [`core/guestaot.nupp`](../../../src/nupp/core/guestaot.nupp), 166 lines,
  compiles checked guest bodies ahead of time into optional native entries
  under a versioned profile, `nupp-aot-profile/1`.

All three publish through
[`runtime/core/compiledcode.nupp`](../../../src/nupp/runtime/core/compiledcode.nupp)
(311 lines) and the bridge's `nupp_core_code` export
(`native/corebridge/main.c`), which refuses unless `NUPP_CORE_JIT=1` is set.
Code records live in an arena as a root range, held and adopted on tier-up.
Nothing writes a perf map or jitdump, and nothing deoptimizes.

The owned backend, `src/nupp/compiler/backend/`, is 13,085 lines: x86-64 encoders
and relocations (`x64/code.nupp`'s `Relocation`), arm64 encoders
(`arm64/encode.nupp`, `arm64/target.nupp`), and `nativegraph.nupp`, which lowers a
graph. It reads no object file. The clang comparison
(`tests/compiler/pe/codeharness.lua`) renders a handler graph to C against the
ABI in `native/corec/nuppcore.h`, which already uses `preserve_none` and
`musttail`. `scripts/toolchain.pins` pins clang at
`BACKEND_CLANG_VERSION=23.1.1`.

The compiler itself is built by `scripts/core-self-build`, which
`nupp fixpoint` uses for its stages, and runs on today's core.

### Where the tier lives

| Directory | Holds |
| --- | --- |
| `src/nupp/core/stencils/` | The generator: specialization of each handler, the C rendering, the ELF object reader, the register conventions and the variant set |
| `src/nupp/core/stencils/tables/` | `arm64.nupp` and `x64.nupp`, the stencil tables the generator writes and a test holds to it |
| `src/nupp/core/stitch/` | The stitcher: typed bytecode and a stencil table in, code bytes and a position map out, required by the runtime's hot-function path and the compiler's dev build alike, with the perf map and jitdump writer |
| `src/nupp/compiler/queries/code.nupp` | The Code query kind |
| `native/corec/stencilcalls.c` | The way into stitched code, out of it, and from it to the runtime, per operating system |
| `native/corec/stitchhandlers.c` | The handlers that go from the interpreter into stitched code, the one that stops at a breakpoint, and what stitched code has the runtime do for it |
| `src/nupp/runtime/core/stitching.nupp` | Each function's state at run time, the call of the stitcher, and breakpoints |
| `src/nupp/runtime/core/stitchindex.nupp` | The one copy of each instruction that indexes or compares values of any type |
| `native/corebridge/` | The address of what a stencil names |
| `bench/gates/` | The `stencil-speedup` gate |

### Generating the stencils

The generator takes each declaration in `opcodes.list` and its handler, and
evaluates the handler with the opcode, its operand kinds and types, and the
variant's operand locations as static values. The binding-time check the
interpreter generator runs (`build/declarations/bindingtimes.nupp`) is the
same check here: an operand marked dynamic in a variant may reach only a hole,
a register of the convention or a frame access. A handler that would read a
static operand at run time is refused with the handler's position.

The result is one graph per variant. The renderer writes it as one C function
with the stencil convention's signature. A hole is an `extern` symbol whose
address is the patched value: a frame slot's offset, `NUPP_HOLE_SLOT_I_A` and
the like, an operand's value, a constant, or the instruction's address. The
continuation is a `musttail` call to `NUPP_HOLE_NEXT`, a jump goes to
`NUPP_HOLE_TARGET`, and a handler that enters another function, returns or
fails goes to `NUPP_HOLE_EXIT` with the program counter and the integer and
float windows in its first three integer arguments.
`native/corec/nuppstencil.h` declares the holes and the accesses through them.
`src/nupp/core/stencils/render.nupp` renders the clang comparison's graphs as
well, so the comparison and the stencils read the same C.

Blocks that only lead to a failure are rendered as a second function of the
stencil, so the code that continues ends with the jump to its successor.

Clang compiles every variant of an architecture to assembly. Clang emits a
conditional tail call as a branch over a jump, so `layout.nupp` threads each
branch to where it ends up, drops the jumps nothing reaches and puts the block
that goes on to the next instruction last. The assembler then writes one
relocatable ELF object. The flags are `-O2 -fno-asynchronous-unwind-tables -fno-stack-protector`, a
code model that makes every hole a relocation, and `-ffixed-x18` on arm64,
which Darwin and Windows reserve. ELF serves every operating system because a
stencil's bytes only call the shims and patched addresses, never the
platform's own ABI. The reader, `src/nupp/core/stencils/elf.nupp`, takes the
`.text` bytes of each function and its relocations and refuses any
relocation type outside the short list the stitcher patches. A trailing jump
to `NUPP_HOLE_NEXT` is recorded as elidable, so a stencil followed by its
successor falls through.

`nupp task stencils` runs the generator with the pinned clang and writes the
two tables, each with a digest of the C it was made from. A table holds one
string per opcode, since a string constant is at most 64 KB. Tables are checked
in, as the compiler's opcode table is, because
the pinned seed builds the compiler from its sources alone (R12) and because a
build host need not have clang. `stencilstest` regenerates them and compares
bytes when the pinned clang is on `PATH` or named by `CLANG`. Without it the
suite still renders the C and compares its digest, so a table left behind by a
handler change fails on every host.

### Register convention and variants

Every stencil takes the same arguments under `preserve_none`: the frame, its
first value slot, the execution context, four integer or reference cache
registers and two float cache registers. The integer and float slots follow the
value slots in a frame, so the first value slot's address reaches every slot
but a vector's, which the frame points at. Clang assigns them to registers, so the convention is
the argument order, and the stencil tables record which machine register
each landed in for the debugger and the shims. A stencil that calls the runtime
does not keep its cache registers, and its table entry says so.

The stitcher walks a function once and keeps a cache map from slot to
register. An instruction whose operands are cached, or constants, takes the
variant that reads them there; its result stays in a cache register when the
next instruction reads it. The cache is written back to the frame at every
block entry, call and safepoint, where the frame is canonical. Those are the
transfer points of R4, and the stitcher records a flushed entry for each in
the function's position map.

An opcode has at most eight variants, chosen by the generator from a variant
list in `src/nupp/core/stencils/variants.nupp`. A location pattern outside
the list takes the generic variant, which reads every operand from the frame
and writes its result there. `stencil-variants` sets the list from measured
operand-location counts on the gate fixtures.

### Stitching and publication

Stitching a function copies its stencils in bytecode order, patches operand,
constant and target holes, elides fall-through jumps and appends a position
map from each bytecode position to its code offset and cache state. Code goes
through `nupp_core_code`, under `NUPP_CORE_JIT=1`.

Stitched functions share pages. The stitcher maps 1 MB at a time and adds each
function's code to it with the bridge's `CODE_ADD`, which makes only the pages
the code lands in writable, and executable again before it returns. Pages
belong to one program and only its thread runs them, so none of its code runs
meanwhile. A mapping per function would take at least a page each, which for
the compiler's 13,825 functions is 226 MB with macOS's 16 KB pages. The runtime
unmaps them when the program ends.

On arm64 a conditional branch straight to `NUPP_HOLE_TARGET` reaches 1 MB, or
32 KB when it tests one bit. A jump placed after the function's code would be
as far away, so the stitcher refuses a function with a branch that does not
reach, and it stays in the interpreter.

At run time the stitcher is Nupp code the program carries
(`src/nupp/core/stitch/service.nupp`), which installs itself in the runtime
(`src/nupp/runtime/core/stitching.nupp`). Installing it puts four handlers in
the entry's dispatch table, for `ENTER`, `CALLT`, jumps and returns. The interpreter's own handlers don't change, so a program without the stitcher
pays nothing for it.

A function's calls and backward jumps are counted, and it is stitched on its
4096th call, on its 16384th backward jump, or by a mix of both. Stitching one
takes as long as thousands of its calls, because the stitcher runs in the
interpreter, so a lower count makes a short program slower. Stitching may take
a tenth of the processor time the program has used. A function that is hot
after that is put off until it has run as much again, so the time a program
loses to stitching is bounded and its hottest functions come first. A program
that installs the stitcher can ask for another number of calls, which has no
such bound, and the tests ask for one. The `ENTER` that makes a function hot calls the stitcher and then runs
the code it made. `CALLT` enters a function past its `ENTER`, so its handler
has the function stitched before it makes the call. A
loop that makes its function hot goes on at the header's flushed entry with the
frame as it is. Each function's state is a word in a table by its id: a count,
its code's address, or that it stays interpreted.

The compiler starts the stitcher in its own instance (`tools/vm/coreroot.nupp`)
and in each worker's (`runtime/workerentry.nupp`) when it runs with
`NUPP_CORE_JIT=1`. A program with workers does not carry the stitcher unless it
names it, and its workers then start it as well.

An instruction with no stencil, such as an untyped call, is stitched as
`STEP`, which calls the runtime without leaving stitched code. The runtime has
the interpreter's handler run that one instruction, by giving the context a
dispatch table whose every handler returns, and the code goes on after it. A
`CALLT` is `STEP` too: the runtime makes the typed call itself. A backward jump
tests inline that the runtime has nothing to do there, charges the budget if
there is one, and jumps to the loop's header. It does what `STEP` does when the
program is stopped or out of budget, a finalizer waits, back edges are counted,
there is a breakpoint, or the function has other code by now. A string's length
is read inline too, and any other value's is a `STEP`. An untyped instruction
that means what a typed one does, such as a copy, a forward jump or an index, is
stitched as the typed one instead.

After a call or a return, the runtime answers the address of the code of the
function it reached, and the stencil jumps there. It answers the way out to
the interpreter instead when that function has no code, when an instruction
yields or raises an error, and when it made the runtime forget the code, as a
breakpoint does. `LEAVE` is the way out at one instruction, and is stitched
where there is a breakpoint. Tier 2 deopt lands on a flushed entry too, once
optimizing-tier builds it.

The instructions that index or compare values of any type (`GETKEY.V`,
`SETKEY.V`, `GETIDX.V`, `SETIDX.V` and `EQ.V`) are not copied, and neither is
the load of a constant (`K`). Their stencils call one function each in the runtime
(`src/nupp/runtime/core/stitchindex.nupp`), because a copy took 300 to 450
bytes and such copies were more than half of all stitched code.

Calls from a stencil into the runtime, for allocation slow paths, failure and
the dynamic edge, reach what `native/corec/stencilcalls.c` names. Every
system but Windows x64 takes a stencil's call as it is, so there a stencil
calls the runtime's own function. On Windows x64 it calls one that takes
System V's arguments and passes them on as Win64's.

The same file enters and leaves stitched code, in assembler that names each
register. A stencil's convention is what the pinned clang makes of
`preserve_none`, which the clang that builds a runtime need not share. So the
interpreter calls stitched code, which returns where it left: at the next
instruction of whatever frame is active, or with the word that ends the run.

### Dev builds

A dev image carries a code section beside its typed bytecode: each function's
stitched bytes in a slot with slack, and an entry table the runtime maps at
load. The Code query kind, keyed by function and tier, stitches one function
from its lowering query's result. After a body edit, the dev build reruns the
code queries whose inputs changed and writes each result into its slot, or
appends it and repoints its entry when it outgrew the slot. Nothing else in
the image moves, so a body edit relinks nothing.

### Self-build on the new core

`scripts/core-self-build` lowers the compiler with the typed lowering and runs
it on the new core, stitched as it runs where the host has a JIT. Then the fixpoint's stage 1, built by the pinned seed on today's core,
builds stage 2 on the new core, and stage 2 builds stage 3, which must match
it byte for byte. `bin/nupp` runs the new core by default, and `--core typed`
is removed.

This needs nothing of dev builds: a compiler that stitches what it runs is
enough. So the self-build, the typed seed and the deletions come before the
phases that choose variants and build dev binaries.

The untyped bytecode cannot go in the same step. The pinned seed's image is
untyped, and the runtime must keep loading it until the pin moves (R12). So a
seed whose image is typed bytecode is released and pinned first, and the
deletions follow.

### Debugging

A breakpoint is the address of an instruction. While a program has one, the
dispatch table sends every opcode to a handler that looks its instruction up
and calls the program's function before running it. The bytecode doesn't
change, because the runtime reads the instruction a frame waits at. A
function's code is stitched again when it gains or loses a breakpoint, with
`LEAVE` at each, so stitched code elsewhere keeps its speed. On Linux,
`NUPP_CORE_PERF=map` appends each published function to `/tmp/perf-PID.map`,
and `NUPP_CORE_PERF=jitdump` writes the jitdump records `perf inject` reads.
Neither is written by default.

### The speedup gate

`bench/gates/run --gate stencil-speedup` runs the AWFY fixtures on the new
core twice, with `NUPP_CORE_JIT` unset and set, and reports the ratio of the
interpreter's time to stitched code's with 95% confidence intervals, as the
[performance gates](../performance/performance-gates.md) report every ratio.
Stencils earlier missed: `baseline-stitch` was no faster than the interpreter
([partial-evaluation-compiler Decision 11](../../done/compiler/partial-evaluation-compiler.md))
because untyped operands went through frame windows. Typed operands in cache
registers are what this spec changes.

Tier 1 lands on correctness: the conformance suite on stitched code, and the
compiler building itself. If it is slower than the targets, it is improved by
[performance tuning](../performance/performance-tuning.md#tasks), whose
`stencil-measured` and `stencil-dev-measured` record both numbers. Dropping the
tier for its speed is a later decision for the owner, not a condition here.

### Deleted

The `stencil-deletions` phase deletes:

- `vm/corebytecode.nupp` and every untyped instruction shape in
  `runtime/core/chunkopcodes.nupp` and `chunkadmission.nupp`, with the
  untyped image decoder;
- `runtime/core/gueststep.nupp` and the guest operations only it calls;
- `pe/handlers.nupp`'s derivation of handlers from `step`, `pe/tierup.nupp`'s
  kit route and `pe/background.nupp`'s kit, and `core/guestaot.nupp` with
  its profile, since each compiles only the untyped bytecode.

A typed function still runs some of the old instructions, such as `NewTable`,
`LibCall`, `NewClosure` and `Ret`, which only `gueststep` handles. Their handlers
move to family files first, each keeping its number, so an image that uses one
runs as before. The pinned seed builds the runtime from these sources, so its
own builder has to take a number that `gueststep` leaves: the move waits for the
typed seed.

`pe/graphstage.nupp`, the owned backend and generated C stay for
optimizing-tier. Until it lands, hot code runs in stitched code rather than
in the loops `pe/tierup.nupp` compiles today.

### Rejected alternatives

- **A hand-written template JIT or single-pass baseline compiler.** It is a
  second implementation of every opcode, which R1 forbids.
- **Stitching a whole module at load.** It costs memory and start-up for
  functions that never run, or run once. Run-time code is stitched when hot.
- **Generating stencils at build time.** The pinned seed has no step that
  runs clang before building the compiler, and requiring clang of every build
  host would make it a dependency of `nupp build`. The checked-in tables are
  the generator's output, held to it by `stencilstest`.
- **Reading Mach-O and COFF as well as ELF.** The stencils call no platform
  ABI, so one object format per architecture yields the same bytes, and one
  reader is a third of the code.
- **Rendering stencils through `compiler/cemit/`.** Generated C is deleted
  in phase 5 of the core rewrite, and tier 1 must outlive it.
- **Keeping cached values in registers across blocks.** Transfers between
  tiers would need a cache description at every position instead of a jump to
  a canonical frame, which is what makes deopt and on-stack replacement cheap
  (R4).

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_stencil_library["stencil-library Generate stencils from the handlers"]
    stencil_render["stencil-render Render specialized handler graphs to C under src/ (R2)"]
    stencil_specialize["stencil-specialize Specialize each handler on its operand locations (R1, R3)"]
    stencil_objects["stencil-objects Read clang's relocatable ELF objects (R2)"]
    stencil_tables["stencil-tables Write the stencil tables with the pinned clang (R1, R2)"]
  end
  subgraph phase_stencil_run["stencil-run Run code loaded at run time on stitched code"]
    stencil_stitcher["stencil-stitcher Stitch a function from its stencils (R3, R4)"]
    stencil_shims["stencil-shims Call the runtime from stencils through per-system shims (R5)"]
    stencil_first_call["stencil-first-call Stitch run-time code on first call (R7)"]
    stencil_transfer["stencil-transfer Move between the interpreter and stitched code by a jump (R4)"]
    stencil_hot_functions["stencil-hot-functions Stitch only hot functions, into shared pages, in the compiler too (R7)"]
    stencil_stay["stencil-stay Stay in stitched code across calls and what has no stencil (R7)"]
    stencil_conformance["stencil-conformance Pass the conformance suite on stitched code (R5)"]
    stencil_debug["stencil-debug Map breakpoints and publish code to perf (R8)"]
  end
  subgraph phase_stencil_self_host["stencil-self-host Build the compiler on the new core"]
    stencil_typed_pieces["stencil-typed-pieces Compile typed programs a module at a time (R10)"]
    stencil_self_build["stencil-self-build Build the compiler with itself on the new core (R10)"]
    stencil_default_core["stencil-default-core Run the new core by default and remove --core typed (R10)"]
    stencil_seed_release["stencil-seed-release Publish a seed whose image is typed bytecode"]
    stencil_pin_move["stencil-pin-move Pin the typed seed (R12)"]
  end
  subgraph phase_stencil_deletions["stencil-deletions Delete the untyped bytecode and the gueststep handlers"]
    stencil_typed_handlers["stencil-typed-handlers Handle in typed families the old instructions typed code uses (R11)"]
    stencil_delete_untyped["stencil-delete-untyped Delete the untyped bytecode (R11)"]
    stencil_delete_gueststep["stencil-delete-gueststep Delete the gueststep handlers and what compiles them (R11)"]
  end
  subgraph phase_stencil_gate["stencil-gate Build the speedup gate and choose the variants"]
    stencil_speedup_gate["stencil-speedup-gate Add the stencil speedup gate (R9)"]
    stencil_variants["stencil-variants Choose the variant set from measured operand locations (R3, R9)"]
  end
  subgraph phase_stencil_dev_builds["stencil-dev-builds Build dev binaries from stencils"]
    stencil_code_query["stencil-code-query Add the Code query kind (R6)"]
    stencil_dev_image["stencil-dev-image Write stitched code into the dev image (R6)"]
    stencil_dev_patch["stencil-dev-patch Patch a re-stitched function into the image in place (R6)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  stencil_render --> stencil_specialize
  stencil_specialize --> stencil_objects
  stencil_objects --> stencil_tables
  stencil_tables --> stencil_stitcher
  stencil_stitcher --> stencil_shims
  stencil_shims --> stencil_first_call
  stencil_first_call --> stencil_transfer
  stencil_transfer --> stencil_hot_functions
  stencil_hot_functions --> stencil_stay
  stencil_stay --> stencil_conformance
  stencil_conformance --> stencil_debug
  stencil_debug --> stencil_typed_pieces
  stencil_typed_pieces --> stencil_self_build
  stencil_self_build --> stencil_default_core
  stencil_default_core --> stencil_seed_release
  stencil_seed_release --> stencil_pin_move
  stencil_pin_move --> stencil_typed_handlers
  stencil_typed_handlers --> stencil_delete_untyped
  stencil_delete_untyped --> stencil_delete_gueststep
  stencil_delete_gueststep --> stencil_speedup_gate
  stencil_speedup_gate --> stencil_variants
  stencil_variants --> stencil_code_query
  stencil_code_query --> stencil_dev_image
  stencil_dev_image --> stencil_dev_patch
  spec_core_interpreter --> stencil_specialize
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
- [ ] `stencil-run` Run code loaded at run time on stitched code (**PHASE**)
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
  - [ ] `stencil-conformance` Pass the conformance suite on stitched code (R5)
    - `NUPP_CORE_TYPED=1 NUPP_CORE_JIT=1 ./bin/nupp test --fresh --group=conformance`, whose harness stitches each function on its first call, passes every case the interpreter passes, on arm64 and x86-64 Linux, on macOS and on the Windows legs.
  - [x] `stencil-debug` Map breakpoints and publish code to perf (R8)
    - Door: one-way: `NUPP_CORE_PERF` is a new environment variable with the values `map` and `jitdump`.
    - An in-process test sets a breakpoint at every position of a fixture function and stops at each in order, and on Linux reads every published function from the perf map and from the jitdump file.
- [ ] `stencil-self-host` Build the compiler on the new core (**PHASE**)
  - [x] `stencil-typed-pieces` Compile typed programs a module at a time (R10)
    - In-process tests link typed modules compiled apart into the executable the whole program compiles to, and have the linker refuse a call whose callee has another typed entry than its caller expects.
    - `NUPP_CORE_TYPED=1` builds the compiler with any number of workers, and fails if the compiler it makes holds no typed function.
  - [ ] `stencil-self-build` Build the compiler with itself on the new core (R10)
    - `scripts/core-self-build` lowers the compiler to typed bytecode and runs it on the new core, and `nupp fixpoint --runtime core` passes with stages 2 and 3 on it, byte-identical, on Linux and macOS.
  - [ ] `stencil-default-core` Run the new core by default and remove `--core typed` (R10)
    - Door: one-way: removes the `--core typed` option of `nupp run`, `nupp build` and `nupp bc`.
    - `bin/nupp` runs on the new core, `--core` is refused as an unknown option, and the full test suite passes on it.
  - [ ] `stencil-seed-release` Publish a seed whose image is typed bytecode (**MANUAL**)
    - Door: one-way: a published release that later pins and outside builds fetch.
    - The release carries a core seed for every host in `STAGE0_CORE_HOSTS`, its image is typed bytecode, and each seed runs on its host.
  - [ ] `stencil-pin-move` Pin the typed seed (R12)
    - The `STAGE0_CORE_*` entries in `scripts/toolchain.pins` name the new release with verified digests, and `nupp fixpoint --runtime core` passes from the new pin on Linux and macOS.
- [ ] `stencil-deletions` Delete the untyped bytecode and the `gueststep` handlers (**PHASE**)
  - [ ] `stencil-typed-handlers` Handle in typed families the old instructions typed code uses (R11)
    - Every instruction a typed function runs has a handler in a family file, with the number and the results it has in `gueststep`, and `gueststep` has no arm for it.
    - An in-process test compiles functions that between them use each of these instructions and finds no other old one in them, and the conformance suite passes with and without `NUPP_CORE_JIT=1`.
  - [ ] `stencil-delete-untyped` Delete the untyped bytecode (R11)
    - Door: one-way: the runtime stops loading images in the untyped format.
    - `vm/corebytecode.nupp`, the untyped shapes in `runtime/core/chunkopcodes.nupp` and `chunkadmission.nupp` and the untyped image decoder are gone, loading an untyped image is refused with its format named, and `nupp fixpoint --runtime core` passes.
  - [ ] `stencil-delete-gueststep` Delete the `gueststep` handlers and what compiles them (R11)
    - `runtime/core/gueststep.nupp`, the guest operations only it calls, `pe/handlers.nupp`'s derivation from `step`, the kit route of `pe/tierup.nupp` and `pe/background.nupp`, and `core/guestaot.nupp` are gone, and `nupp fixpoint --runtime core` passes.
- [ ] `stencil-gate` Build the speedup gate and choose the variants (**PHASE**)
  - [x] `stencil-speedup-gate` Add the stencil speedup gate (R9)
    - Door: one-way: `stencil-speedup` is a new `bench/gates/run` gate name and a new value in its report schema.
    - `bench/gates/run --gate stencil-speedup` reports the interpreter-to-stencil ratio per AWFY benchmark and by geometric mean with 95% confidence intervals, and `bench/gates/run --schema` names it.
  - [ ] `stencil-variants` Choose the variant set from measured operand locations (R3, R9)
    - `src/nupp/core/stencils/variants.nupp` lists the variants the operand-location counts from the gate fixtures select, no opcode exceeds eight, and the phase PR records the counts and the share of instructions that took a generic variant.
- [ ] `stencil-dev-builds` Build dev binaries from stencils (**PHASE**)
  - [ ] `stencil-code-query` Add the Code query kind (R6)
    - Start it once `incr-query-kinds` and `incr-bodies` in [incremental-core](incremental-core.md) and `interp-queries` in [core-interpreter](core-interpreter.md) are done. It needs nothing else of either spec.
    - `src/nupp/compiler/queries/code.nupp` declares the kind and `kinds.list` appends it, and after the private body edit in `bench/compiler-reuse/edits.py` only the edited function's code query reruns.
  - [ ] `stencil-dev-image` Write stitched code into the dev image (R6)
    - Door: one-way: dev images gain a code section and an entry table that the runtime loads.
    - A dev image built from a fixture project runs every function from its code section, and an in-process test loads one whose code section is missing or corrupt and runs it on the interpreter.
  - [ ] `stencil-dev-patch` Patch a re-stitched function into the image in place (R6)
    - After a private body edit, an in-process test finds the image bytes changed only in the edited function's slot and entry, or only in an appended slot and its entry when the function outgrew its slot.
