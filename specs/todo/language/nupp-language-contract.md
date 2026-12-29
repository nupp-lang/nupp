---
category: Language
---

# Nupp language and standard library

Nupp defines its own language and standard library. Keep familiar Lua calls
where they express a useful Nupp operation.

```nupp
local root = math.sqrt
assert(root(9) == 3)
local flags = math.u32.wrap(-1)
assert(flags >> 24 == 255)
```

## Requirements

The first example needs a square root. The second needs 32 unsigned bits.
Both belong in `math`. A Lua release adding a function, accepting
another argument or printing a different error creates no work for Nupp.

- Define behavior in Nupp's reference and test it against Nupp programs.
  A difference from Lua alone is neither a bug nor a release gate.
- Keep local functions, closures, multiple returns, method calls and
  coroutines. The [language core](../../design/planning/rewrite-core/language-core.md)
  defines values, collections, errors and the boundary of `any`. Preserve
  short names such as `string.sub`, `io.open` and `require`. Text matching
  is the string helpers and `regex`, as
  [text matching](../standard-library/nupp-text-patterns.md#requirements)
  says. Use typed
  arguments, results, effects and ownership where the operation calls for
  them.
- Use one ordinary `.nupp` module for an implementation and its checked
  exports. Drop `.d.nupp` and the separate declaration-file mode.
- Use the [library inventory](../../design/standard-library/nupp-library-inventory.md)
  for public names only. Exclude private helpers, private runtime services and
  provider implementations. Separate retired public names from the target
  API. Update the inventory when a decision changes.
- Support compiling and evaluating Nupp source at run time, including
  expressions, functions and modules. Keep ordinary bindings stable across
  evaluations. Give hot reload an explicit way to replace code.
- Spend no work extending Lua source, library, bytecode, C API or LuaJIT
  compatibility. A useful feature needs a Nupp use case and tests of its own.

## Design

The [language core](../../design/planning/rewrite-core/language-core.md)
defines the value model: numbers, strings, records, structs, interfaces,
collections, errors and effects. Where a rule below differs from it, the
language core governs. This spec holds the source, tooling, library and
diagnostics rules that build on it.

The rules below govern new work immediately. The tasks migrate existing
callers before removing behavior. Keep the pinned seed, the test runner
and the repository's packaged programs working throughout the migration.

### Source and tooling

`.nupp` is the sole source format for new modules.
A program can use familiar syntax without promising that every Lua program
parses, checks or runs. Reserve names when a Nupp feature needs them. Give
existing Nupp callers a diagnostic and a migration for a breaking change.

`.lua` is a legacy input with no compatibility guarantee, accepted until
the new core becomes the default, as
[editions and migration](editions-and-migration.md) plans. Keep
compatibility logic out of new features and optimizations. A Lua script run
by CI imposes no requirement on the Nupp VM.

Editions and migration owns the manifest: `package.nupp` replaces `nupp.lua`,
which stays readable by the pinned seed until the pin moves. The
[test suite reset](../testing/test-suite-reset.md) moves the tests to Nupp.
Keep tests of Nupp syntax, diagnostics and round trips.

### One interface per module

A source module defines its own public interface. For example, the library
template exports `greet` with its argument and result types in the function
definition. Its consumer, the editor and the documentation generator read
the same checked exports. Changing the result type changes the interface
fingerprint. An edit confined to the body preserves the interface, subject
to the usual dependencies on compile-time evaluation and inlining.

Resolve a module once. Never prefer or merge a companion declaration.
Reject the retired `.d.nupp` suffix at discovery and on explicit input with
a diagnostic pointing to the ordinary module and the migration. Reject
duplicate providers for one module. Do not interpret `widget.d.nupp` as
`widget.d` or silently run a former declaration as code.

Use ordinary interfaces for injected dependencies and checked adapters
for dynamic providers. Check values at the boundary before admitting them.
A package distributed without source can carry interface metadata derived
from its checked build. Verify the metadata against the artifact, compiler
format and target. Never ask authors to maintain a second signature list.

Use `cdef function` for a C symbol in an ordinary module. For a VM operation
with no Nupp body, bind a checked declaration to a compiler-registered
operation in the owning module. Match module identity, operation, signature,
effects, ownership and target ABI before granting intrinsic behavior. Check
provider availability at link time. A matching path or name alone grants
nothing. Keep normal checking active for the whole file. Empty bodies and
placeholder values cannot stand in for implementations.

### Stable bindings

Resolve ordinary imports and builtins once per linked program or module
instance. After initialization, a standard namespace and its nested
namespaces are read-only through every alias, including `any` and raw
writes. A local called `math` can shadow the builtin. A local alias of the
real `math.sqrt` keeps its intrinsic identity. Mutable data exported by a
module follows its declared type. Binding stability does not freeze that data.

Keep the module registry private. A host supplies dependencies when it
creates an instance. A test can supply a different implementation with the
same checked interface in another instance. The two instances keep their own
bindings. Preserve cycle handling, initialization order, failure cleanup
and the identity of a module required twice in one instance.

Remove public mutation through `_G`, `_ENV`, `getfenv`, `setfenv`,
`package.loaded`, `package.preload`, paths and searcher chains. A legacy
loader can keep its own mutable environment. It cannot change a linked
Nupp binding. A dynamic lookup checks its result before it can satisfy a
typed import. Keep native dependencies behind checked C bindings and the
host's registered providers. Exclude `package.loadlib` and LuaJIT controls.

### Runtime evaluation

Use the same checker, typed IR, verifier and module linker for source
supplied at run time and at build time. A source unit contains verified
portable IR. Calling `unit:run` uses the optional interpreter. No source
request invokes native lowering.

A package that uses these calls includes the front end, interpreter,
prelude and standard library inputs it needs. A host that excludes
them can run prebuilt native artifacts. Report an unavailable capability
at build time when known, otherwise before loading the unit.

| Call | Input | Result |
| --- | --- | --- |
| `compiler.compile<T>` | Source text, source name and import interfaces | `unit, nil` or `nil, err` |
| `compiler.load<T>` | A file and import interfaces | The same, with the file's path as each span's file |
| `unit:run(imports)` | Implementations of the declared imports | The expression value, function or module exports of type `T` |

```nupp
const interfaces = compiler.imports<{i: integer}>()
local unit, err = compiler.compile<integer>("10 + i", "sum", interfaces)
if not unit then
    print(err.diagnostics)
    return
end
if #unit.diagnostics > 0 then
    warn(tostring(unit.diagnostics))
end
assert(unit:run({i = 32}) == 42)

local plugin = assert(compiler.load<Plugin>(path, interfaces)):run(modules)
```

`interfaces` declares each import as a field of a type, here `i` as an
`integer`. The argument of `unit:run` has that same type, so the caller's
values are checked when the program is built. `unit:run` also checks them
as it starts and raises an error naming the import, because a value can
reach it through `any`. It looks at every field and entry. It doesn't walk
an instance of the declared record, whose fields were checked when it was
made. A function value doesn't show its signature, so `run` only checks
that it is a function. What typed code must check about one is part of
`interp-dispatch` in [core-interpreter](../compiler/core-interpreter.md).

The type arguments are erased from the program, so the checker sends each
call to an internal function that also takes them, as an encoded interface
image. The public signatures don't show that argument.

`unit:run` returns only the value. Cancellation comes from the task that runs
it, and snapshots from `nupp.snapshot`, so a unit has no calls for either.

A saved `Unit` holds a digest of its code, its name and its import types. `run`
finds the code by that digest and raises an error in a program that has not
compiled the source. A function or a paused coroutine is restored only in the
process that saved it: the save identifies code by everything the program has
compiled since it started, in order. Restoring one elsewhere would put
executable code in the save, which is a decision for the snapshot format.

A coroutine saved in the first run of a module that `require` loads is restored only
while that module isn't loaded: the module has one state, and the restored run would
give it a second. A unit's instance is restored beside the one it was saved from.

A unit is the compiled, checked result: a reusable entry with a result
contract and declared imports. Source text remains a chunk. On success,
`unit.diagnostics` holds warnings and notes. On failure, the typed
compile error `err` carries all errors, warnings and notes in
`err.diagnostics`. Its `__tostring` renders them, so
`assert(compiler.compile(...))` raises with the full report and a
protected caller can still read each span. A missing compiler
capability, an unreadable file and a refused permission also fail
through `err`, as diagnostics without a source place under their own
codes, as the CLI reports them. `err` means only that no unit was
produced. `unit:run` raises its errors as any call does, so the two
failures never share a channel.

For an expression, compile a Nupp entry that returns it. Compiling
`6 * 7` or `return 6 * 7` with an expected `integer` succeeds. Running
the unit returns `42`. Compiling `"42"` against that contract fails
before any initializer runs. A name the source uses must be a declared
import. Without a type argument the unit returns `unknown`
for the caller to narrow. Check the type, effects, ownership and nominal
identity of imports and results. Reject an unverified dynamic claim at a
typed boundary. A missing import never falls back to an ambient global.
Validate each supplied module against its checked interface before any
application initializer runs. A different instance can share compiled
code only if all assumptions used to specialize that code still hold.

Each run creates a fresh instance with its own bindings and state.
Keep execution separate so the caller can handle a raised error,
cancellation or suspension as for any Nupp call. Honor host permissions,
compile-time input rules and execution budgets. A loader with explicit imports alone does not isolate hostile code.
A package that omits the compiler reports the missing capability before
execution and can still run its bundled code.

Key cached code by source, result contract, import interfaces, observed
compile-time inputs, compiler and target. Bind actual instances separately.
Verify cached images before use. Keep code alive for returned functions,
suspended frames and snapshots. Loading another unit cannot replace an
existing target. Explicit reload verifies the interface and invalidates
dependent compiled calls at a safe point.
See [runtime contracts](../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#design)
for image admission and [handlers and staging](../../design/planning/rewrite-core/handlers-and-staging.md)
for execution. Keep binary installation internal. Retire the public Lua
`load` family and `string.dump` after their callers have replacements.

### Diagnostics

One diagnostic type serves the checker, lints, the text report, `--json`,
the language server and runtime compilation. Each of those renders or
returns the same value. A diagnostic is plain data in byte offsets.

```nupp
export record compiler.Span
    file: string
    offset: integer
    length: integer
end

export record compiler.Related
    span: compiler.Span
    message: string
end

export record compiler.Edit
    span: compiler.Span
    newText: string
end

export record compiler.Fix
    title: string
    edits: {compiler.Edit}
end

export record compiler.Diagnostic
    severity: "error" | "warning" | "note"
    code: string
    message: string
    span: compiler.Span
    help: string?
    notes: {string}?
    related: {compiler.Related}?
    fixes: {compiler.Fix}?
    lint: string?
end
```

A span's `file` is a path or the source name given to `compile`. Its
`offset` is the 1-based byte where it starts and `length` counts bytes.
An offset of `0` means the diagnostic has no place in source. `code` is
the stable code an `@allow` names. Derive the reference anchor from the
code, as `--json` does, rather than storing it. Leave `notes`, `related`
and `fixes` nil when empty, so a typical diagnostic is two records.

A `compiler.Diagnostics` value is an array of diagnostics, so `#`,
indexing and `ipairs` work. It keeps the source text of each file it
names and builds that file's line starts on first use, shared by every
diagnostic from it. `diagnostics:position(span)` returns the 1-based
line and byte column as two values. `diagnostics:text(span)` returns the
covered source. Its `__tostring` prints the CLI's text report, so
`print(err.diagnostics)` needs no loop. Printing a single diagnostic
renders it the same way.

Store no lines, columns or nested position tables on a diagnostic. The
checker raises one from the token it holds by copying two integers. The
record lives in [diagnostic](../../../src/nupp/compiler/diagnostic.nupp).
`language-units` publishes it in the `compiler` namespace.

A check keeps a second form, `Stored`, whose places do not move when
another declaration is edited. Each of its spans, including those of
related places and fix edits, is `{file, anchor, start, stop}`. `anchor`
is the key of the top-level declaration that holds the span: its name,
then `name#2` for the second declaration of that name in the file.
`start` and `stop` count from the declaration's first token, which is its
first annotation or `export` and never its doc comment. A span outside
every declaration has no anchor and counts from the start of the file. A
stored diagnostic is plain data that is never changed once made, so it
compares by content and can be read back from the cache. A check turns
its stored diagnostics into file offsets in one place, when it returns
them, and orders them there.

Comparing, ordering, deduplicating and matching
an `@allow` against spans is integer arithmetic. A fix applies as byte
splices. Renderers convert at their edge: the text report and `--json`
to 1-based byte positions, the language server to its negotiated
encoding through [lsp text](../../../src/nupp/tools/lsp/text.nupp).
The language server keeps attaching fixes as code actions and choosing
editor severities. No protocol's position model enters the compiler.

Keep the existing severities
`error`, `warning` and `note`. A lint set to `off` emits no diagnostic.
Add a severity only with a use case and its renderers.

### Introspection and lifetime

Keep stack traces, source positions, profiling, logging, benchmarks and
cooperative reload. Expose read-only source and function information.
Allow optimized frames to report logical source locations. Exclude public
hooks, frame-local access, closure cell access, registry access and debug
overrides of metatables. Tooling uses runtime instrumentation for budgets
and compiler metadata for captures. A diagnostic can identify a parameter
directly, without reconstructing Lua stack levels or receiver numbering.

Keep typed operators, indexing and callable values, defined by
[protocol methods](retire-metatables.md#design) in the type's declaration.
Nothing changes a type's behavior after that. Every write path enforces frozen state,
field types and ownership, including through aliases and bulk operations.

Use deterministic cleanup for files, processes and native allocations.
Replace arbitrary `__gc` callbacks and `newproxy` with scoped ownership,
`defer` and checked internal release. No release may resurrect an object.
Preserve weak caches and cyclic identity under the
[storage contract](../../design/planning/rewrite-core/placement-and-collector.md).
Keep byte and allocation statistics. Retire collection requests, mode
selection, pacing controls and hooks that force a collector cycle.
Ordinary calls keep their syntax across suspension. No source lifetime
annotations, `async` or `await` are required.

One source restriction comes with reclamation. Nupp permits cyclic object
graphs but prohibits cyclic ownership. The compiler infers common owners, and
rejects a store only when it can't find a bounded one. The error explains the
cycle and offers a `weak` field or a shared region. The
[cycle rule](../../design/planning/rewrite-core/placement-and-collector.md#cycles)
has the details. No collector is left to free such a ring.

### Numeric operations

Keep ordinary scalar math and the existing `math.f32`, `math.i32`,
`math.u32` and `math.u64` operations with distinct semantics. See
[fixed-width arithmetic](../../../docs/learn/runtime/math.md#fixed-width-arithmetic)
and [numeric semantics](../../../docs/learn/performance/ahead-of-time/numeric-semantics.md).
Binary32 rounding can change a result. Preserve exact integer
comparisons across the binary64 precision limit, wrapping width, signed
zero, NaN policy, explicit conversion and fused rounding. Avoid duplicating
these operations under a new namespace.

For each overlap, compare the declaration, direct call, call through a
value, native implementation and portable fallback. Keep one public form
for equivalent behavior. Remove unused declarations and migrate callers of
redundant aliases. Keep a fallback only for a supported target that needs it.
Use `math.atan(y)` for one argument and `math.atan(y, x)` for a quadrant.
Align the checked exports,
[core calls](../../../src/nupp/compiler/vm/corelibrary.nupp) and
[function values](../../../src/nupp/runtime/libraryvalues.nupp). Migrate
`math.atan2` callers before dropping the alias. Share the operation with
[vector angles](../../../src/nupp/compiler/runtime/math.nupp) while
preserving the zero vector's angle of zero. Test signed zeros, all four
quadrants, infinities and NaNs.

### Random sequences

Use `math.Random(seed)` for an independent sequence. Keep `math.random`
and `math.randomseed` for the default sequence in each instance. Drawing
from one sequence never advances another. Preserve `next`, `integer`,
`range`, `shuffle` and `reseed` on the generator. The same seed and calls
replay within a release across supported targets. A new release may change
the algorithm. Record the release with the seed in reproducible test runs.

Keep the algorithm and state layout private.
Let `state()` return an opaque versioned checkpoint. `setstate` restores a
compatible checkpoint or fails without advancing the generator. Keep exact
sequence and state vectors in implementation tests. Provide a migration
for existing checkpoints before removing the old public generator type.
Use `os.randombytes` for host entropy.

### Delivery

Each change updates declarations, implementations, completion, generated
reference inputs, examples and affected callers together. Preserve pinned
seed decoding and self-builds. If a replacement needs a newer seed, ship
it first and defer removal until the pin supports it. Keep the compatibility
code needed by the old seed internal. Measure any claimed speedup on the
same workload and target.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_language_surface["language-surface Set the public Nupp contract"]
    language_inventory["language-inventory Identify the consumers of each legacy entry"]
    language_prelude["language-prelude Match declarations to the native runtime"]
  end
  subgraph phase_language_math["language-math Simplify the math namespace"]
    language_math["language-math Simplify the math namespace"]
  end
  subgraph phase_language_evaluation["language-evaluation Compile and run checked Nupp at run time"]
    language_diagnostics["language-diagnostics Report every diagnostic as one offset record"]
    language_units["language-units Compile text and files to reusable units"]
    language_instances["language-instances Bind imports and execute independent instances"]
  end
  subgraph phase_language_bindings["language-bindings Publish stable namespaces and imports"]
    language_loader["language-loader Move consumers to explicit imports and host services"]
    language_seal["language-seal Close global and module replacement paths"]
  end
  subgraph phase_language_lifetime["language-lifetime Narrow runtime controls and cleanup"]
    language_gc["language-gc Retire collector controls and keep memory statistics"]
    language_cleanup["language-cleanup Retire application finalizers"]
    language_migration["language-migration Verify the remaining source boundary"]
  end
  subgraph phase_language_modules["language-modules Retire declaration files"]
    language_interfaces["language-interfaces Derive interfaces from checked modules"]
    language_providers["language-providers Move prelude and provider contracts into modules"]
    language_source_only["language-source-only Remove declaration-file resolution and checking"]
  end
  language_inventory --> language_prelude
  language_prelude --> language_math
  language_math --> language_diagnostics
  language_diagnostics --> language_units
  language_units --> language_instances
  language_instances --> language_loader
  language_loader --> language_seal
  language_seal --> language_gc
  language_gc --> language_cleanup
  language_cleanup --> language_migration
  language_migration --> language_interfaces
  language_interfaces --> language_providers
  language_providers --> language_source_only
```
<!-- /task-graph -->

## Tasks

- [x] `language-surface` Set the public Nupp contract (**PHASE**)
  - [x] `language-inventory` Identify the consumers of each legacy entry
    - Compare the inventory with public checked exports, globals, instance methods and public intrinsics. Account for every difference, including aliases and overloads. Keep private implementation details out of the public reference.
    - Record the actual callers and replacement for each retired facility, including manifests, test doubles, CLI loaders, packaged programs and native providers. Distinguish unsupported declarations from running code.
    - The language overview, file guide and reference describe Nupp's supported inputs. Replace universal Lua acceptance checks with named Nupp cases while retaining regressions for existing users.
  - [x] `language-prelude` Match declarations to the native runtime
    - Door: one-way: removing unsupported globals and debug members changes which programs check.
    - In-process checks reject unavailable APIs and cover retained source information, stack traces, logging and reload. Migrate tooling that probes hooks or closure cells before removing declarations.
- [x] `language-math` Simplify the math namespace (**PHASE**)
  - Door: one-way: replace `math.Xoshiro128` with `math.Random`, version its checkpoints and remove `math.atan2` and `math.pow`. Callers and saved state need migration.
  - Reconcile the angle operations and audit the remaining scalar and width-specific entries. Document distinct semantics, migrate duplicate calls and remove unsupported names. Direct and aliased calls agree on each supported route.
  - Migrate the test runner, benchmarks and generator callers to `math.Random`. Test independent streams, replay, reseeding, range bounds, shuffling and checkpoint round trips. Reject incompatible checkpoints without changing the next draw.
  - Test the numeric cases above in ordinary and compiled code, including integers on either side of 2^53 and a fused result that differs from separate operations. Preserve geometry results and its stated tolerances.
- [ ] `language-evaluation` Compile and run checked Nupp at run time (**PHASE**)
  - [x] `language-diagnostics` Report every diagnostic as one offset record
    - Door: one-way: `compiler.Diagnostic` becomes the public record embedded programs and tools read.
    - The checker, lints, text report, `--json` and language server produce and render the record in [diagnostics](#diagnostics). No raise site stores a line or column. In-process tests cover positions from offsets across multibyte text, rangeless diagnostics, related spans in another file, fix edits applied as byte splices, `__tostring` of one diagnostic and of a list, and a cached diagnostic read back unchanged. Compare the text report and the `diagnostics` array in `--json` byte for byte before and after. Exclude timing data. Cover `NUPP2107` configured as `note` in both renderers.
  - [x] `language-units` Compile text and files to reusable units
    - Door: one-way: the public compiler entry points define the result and diagnostic contracts for embedded programs.
    - In-process tests cover expression and function results, module exports, unknown results, wrong imports and results, source positions, permission refusal and a package without the compiler. Compilation runs no application initializer.
    - A successful unit carries warnings and notes in `unit.diagnostics`. A failure returns `nil, err` with errors, warnings and notes in `err.diagnostics`, and `assert` on that pair raises the rendered report with every diagnostic still readable from the caught error. A raise inside `unit:run` stays a raised error.
  - [ ] `language-instances` Bind imports and execute independent instances
    - Run a cached unit twice with isolated state. Cover cycles, failed initialization, cancellation, suspension, retained closures, stale imports and snapshot restoration. Compare results with the same checked build-time module.
    - Run new source through the optional front end and IR interpreter. A native-only package without these capabilities rejects the request before initialization. Exercise reload with a compatible prebuilt artifact.
- [ ] `language-bindings` Publish stable namespaces and imports (**PHASE**)
  - [ ] `language-loader` Move consumers to explicit imports and host services
    - Door: one-way: retiring the public `bit` and `ffi` namespaces changes native and bitwise callers.
    - Migrate `bit` and public `ffi` callers using the inventory. Exercise signed shifts, byte order, formatting, callback lifetimes and provider failures before removing those namespaces.
    - Migrate runner fixtures, module caches, templates and watch mode. Verify two test instances can supply different dependencies without changing a live program. Retain instruction budgets and checked binary admission.
  - [ ] `language-seal` Close global and module replacement paths
    - Door: one-way: public environment mutation, registry writes and Lua loaders cease to be Nupp APIs.
    - Check shadowing and alias identity. Reject writes through nested namespaces, raw operations and dynamic values. A linked builtin call in an evaluated unit emits no environment identity test or replacement branch. Explicit reload still invalidates just its dependents.
- [ ] `language-lifetime` Narrow runtime controls and cleanup (**PHASE**)
  - [ ] `language-gc` Retire collector controls and keep memory statistics
    - Door: one-way: applications lose collector policy controls.
    - Test live bytes, pending releases and weak cache eviction. Migrate collection requests to explicit cleanup or internal measurement. Document removals and check that ordinary targets cannot enable collection.
  - [ ] `language-cleanup` Retire application finalizers
    - Door: one-way: arbitrary finalizer callbacks and proxy creation leave the public API.
    - Prove exactly-once cleanup on success, error, cancellation and abandonment before removing finalizers. Exercise weak cycles, pending operations and shutdown under allocation pressure.
  - [ ] `language-migration` Verify the remaining source boundary
    - Check mixed projects, suite discovery, seed bootstrap and packaged execution. Document migrations for every removed public operation and remove obsolete compatibility checks. No Lua parity gate remains.
- [ ] `language-modules` Retire declaration files (**PHASE**)
  - [ ] `language-interfaces` Derive interfaces from checked modules
    - Door: one-way: new libraries expose their interface through a single source module in the generated template.
    - Generate the library template with a single module. Check that importers, completion, definition lookup, reference generation and packaged builds agree on its exports and invalidate stale results after a signature change.
    - Exercise a typed adapter, a C binding and a registered VM operation. Reject a forged provider, a signature or effect mismatch, an unresolved implementation and a stale package interface. Test ordinary checking beside each binding.
  - [ ] `language-providers` Move prelude and provider contracts into modules
    - Migrate the retained builtins, compiler prelude, runtime calls, worker bindings, VM declarations and fixtures. Remove obsolete entries. Check direct and aliased calls against the same interface.
    - Verify that the pinned seed already supports each binding before using it in self-hosted sources. Leave seed publication to the release process. Verify the pinned build, fixpoint, image loading and packaged programs at each transition.
  - [ ] `language-source-only` Remove declaration-file resolution and checking
    - Door: one-way: projects with companion declarations must migrate their interfaces into modules.
    - Remove suffix search, overlays, special checker exemptions and separate cache entries. Test obsolete inputs alone and beside implementations, duplicate identities, source discovery, runtime compilation and editor diagnostics.
    - Verify that only rejection fixtures mention the suffix as an input. Check a new library end to end and publish migration examples for source, native and dynamic dependencies.
