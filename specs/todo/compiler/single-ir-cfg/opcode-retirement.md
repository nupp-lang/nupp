# Retire legacy VM opcodes

The native core will assign its own stable opcode IDs and share them across
encoding, admission, and dispatch. Once the remaining legacy callers move
to the core compiler, remove the emitter and the handlers that survive only
to run its output.

The implementation tasks live in the [Single IR spec](single-ir-cfg.md#tasks).

## Compatibility evidence

The [opcode audit at `core-dev@094159c83`](https://github.com/nupp-lang/nupp/blob/094159c836ce4ae07ec2d90922d528b355fcd022/src/nupp/compiler/vm/corebytecode.nupp#L105-L125)
started with 168 named graph and legacy VM opcodes. It found 37 with no
compiler emitter and 24 emitted only by the legacy lowerer. Keep the counts
as a baseline and repeat the writer and reader inventory at implementation
time.

The pinned arm64 macOS native bootstrap bundle contains 34 distinct
instruction IDs across 1,467,715 instructions. It uses none of the 37
candidates. Deleting those rows from the ordered table would still change 14
IDs the bundle uses, including `CallK` (50), `Ret` (56), and `NewClosure`
(100). The archived VM seed also uses none of the 37 as instructions, even
though their names appear in its string pool. It uses 14 of the 24
legacy-only instructions. Checked-in legacy images use some of those
instructions as well.

## Stable native IDs

Use the final-core byte recipes as the authority for explicit IDs. Preserve
all published IDs and keep unused slots reserved. Generate admission
metadata from the recipes, and have the C emitter and native guest shim use
the same IDs for dispatch. Preserve existing dispatch aliases in this change.
Keep the named graph operand and control-flow contracts where graph consumers
still use them.

Compare the existing ID map with the new one through a test whose expected
numbers come from the shipped format. Check the generated admission table,
dispatch mappings, and representative encoded chunks. Build through the
current pinned runtime and compiler pair and verify the final two self-build
stages agree byte for byte. This change needs no format or pin update.

## Caller migration and removal

Account for the legacy CLI and library paths as well as the direct
`lower.emit` calls. Move the shared bytecode and image inspection path
first alongside the independent source-chunk work. Then migrate or retire
the hot-reload, packaging, relinking, and benchmark consumers according to
their supported entry points. Keep behavior coverage for each supported
caller, including hot-reload refusal when a change is incompatible and
source lines in CLI and editor listings.

Dispositions of removed `lower.emit` callers:

- `tools/cli/compile.nupp` `compile.image`: deleted with its cache `compiler/vm/imagecache.nupp`. Only a process with `__nupp_load_image` loaded its images, and nothing assigns that global since the Rust VM went. `nupp run` compiles through `corechunk.compileProgram`; test callers moved to `compile.check` or the core chunk compiler; the last, `tests/program.lua` `installSourceModules`, went with that file's VM arms (below).
- `bench/emitbench.nupp` `emit`: deleted. Nothing required it, and the test that loaded its image went with the Rust VM. Core emission is measured by `bench/compiler-reuse` through `corechunk.compileProgram` and `compileModule`.
- `tests/program.lua` `program.image`: re-pointed, same signature, at the core chunk `program.load` builds (`coreartifact.chunk` for a checked module, else `corechunk.compileProgram`). The `listing` argument is accepted and left empty. `program.names` and the new `program.constants` read the chunk's function constants. `installSourceModules` is deleted, and `onVm` answers false for the five suites that still ask.
- Image comparisons that read the checked tree (`interfaceimagetest` recheck determinism): moved to `program.checkedImage`, which lowers the tree as given through `programgraph.compile`. `deriveidentitytest`'s path-spelling case compares the derive identities on the two checked trees instead, since a derived record does not lower without its helper modules.
- Checked forms `lower.emit` lowered and the core refused at first. A record holding an `associated type` now erases (`taggedprofile` `erasedStatement`). `associatedsyntaxtest` compares its core listing, function by function and instruction by instruction, with the listing of the program without the declarations, and runs one. The record's reflection blueprint constant is left out of that comparison, because reflection answers a type's associated types and the two blueprints differ. An interface's associated declarations, on a program whose record implements nothing, are still asserted byte for byte on the chunk. `own.pin` of a C string answers its pointer after evaluating the pointer and then its anchor (`taggedcalls.ownership`), and passes as that pointer in fixed and variadic positions (`taggedforeign`); `ownershiptest` passes one to C. The core keeps a C string as the string itself, which holds what it points into, so the anchor needs no edge. Still refused, each held by an `ownershiptest` assertion that fails when it changes: `own.pin` of any other pointer ("intrinsic execution is not established: pin", `programgraph`), because a bare address is a number on the core and cannot hold its anchor, where the Rust VM's `foreign.pin` stored the anchor on its pointer object; that covers the callback example in `docs/learn/runtime/ownership/borrowing.md`. And the pin the checker proves without `@unsafe` lowers but does not run, because its pointer comes from `ffi.cast<cstring>(text)` and the core carries no `ffi` module; running it needs the core to lower that cast of a string as the string.
- `tests/helpers/providerstate.lua` `vmModule`: deleted with its `loadImage` arm. Instances load through `luaload.instanceLoader`, as they already did on the core.
- `tests/vmdefaultmethodtest.lua` VM arm: deleted. The suite runs its fragments through `program.run`.
- Listing assertions on legacy mnemonics (`vmasserttest`, `vmindexkeytest`, `switchtest`, `simdapiidentitytest`, `soatest`, `apiidentitytest`): removed, keeping each case's behaviour assertions. `vmcolumnarsimdtest`'s two frozen-VM refusals became a run that reads the named field through both forms on the core.
- `tests/tools/coverage/coveragetest.lua` `lowered`: kept and marked legacy only. The core has no coverage request, so it goes or is ported with the decision on coverage.
- `tools/vm/project.nupp` `project.inspect`: its callers moved. `nupp bc` and the language server's `bytecode` and `image` artifacts list the file through `compiler/vm/coreinspect.nupp`, which checks it in the project's environment, lowers it alone as `nupp run` does (`corechunk.describeModule`) and derives its code with `coregraphexecutable.fromChecked`, which keeps each instruction and its line. Listings name core instructions and report the backend as `core`. `project.inspect` itself has no caller left and goes with the rest of `tools/vm/project.nupp`'s legacy entries.
- `tools/hotsession.nupp` `Session:compile`: legacy tail deleted. A session is now made with the lowering its host supplies (`hotSession.new(root, opts, lowerChunk)`), and `tools/cli/watchcore.nupp` passes `corechunk.compileWatched`. The `patch`/`map` text for the Rust VM's `vm.hotPatch`, the `patches` field of a prepared result and the manifest the session built from legacy records went with it; the core manifest comes from `compileWatched`. The hot-reload tests drive sessions through that lowering and run watched programs in process through `watchcore.open`, from inside each test project. What the legacy lowering did under a session and the core does not yet, each held by a case in `tests/integration/reload/hotreloadtest.lua` that fails when it changes: a body that adds a closure is refused as a changed signature (`aBodyThatAddsAClosureIsRefusedByTheCore`); the core manifest reports no record layouts, so the session's `record-layout` refusal is reached only by a lowering that supplies `shapes`, and a record that gains a field is refused as `source-structure` (`sessionRefusesRecordLayoutChanges`); a module with a raw `ffi.cdef` call or a `derive.file` input does not lower under a watch (`sessionKeepsRawFfiDeclarationsOnTheConservativeFallback`, `sessionTracksDeriveProviderFilesystemInputs`).

The older f64 vector operations are the clearest redundant group. The
compiler uses the typed `VOp`, `VSplatN`, `VExtractN`, and span operations
for those roles. Keep these operations and their tests. They also serve
graph and kernel targets beyond the native core bytecode format. Preserve
both signed and unsigned integer comparisons.

Preserve language behavior when deleting legacy-only operations. Core
lowering already handles concatenation and exponentiation through library
calls, varargs through argument packs, and affine cleanup through the
current cleanup protocol. Validate those paths with execution tests along
with the remaining legacy-only feature families. The implementation
inventory should identify the active producer, decoder, and test or fixture
for each surviving operation.

Remove obsolete definitions and handlers after the callers are gone. Keep
support for archived formats while a pinned or otherwise supported reader
still needs it. Migrate fixtures that only test language behavior and
keep fixtures that exercise retained compatibility or rejection. Use
instruction records to check image usage because name pools also hold
ordinary strings. Regenerate derived tables and verify that removing
legacy rows leaves the native bytecode IDs unchanged.

Dispositions of removed callers, one line each:

- `project.emit` entry `nupp.compiler.clif.lower` (the CLIF bootstrap tool image): removed with the CLIF text lowerer and its frozen graph adapters; no successor.
