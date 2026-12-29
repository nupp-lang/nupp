---
repo: nupp
category: Compiler
---

# Execution of typed IR

Nupp compiles programs ahead of time with its own backend. An optional
interpreter runs the same verified IR on hosts that need it.

```text
checked program
  -> portable typed IR with ownership and continuations
       -> Nupp native backend at build time -> executable or library
       -> optional direct interpreter       -> result
```

## Design

### Decisions kept and changed

One [portable IR](typed-bytecode.md) defines execution. The shipping
compiler and language server run as native programs. Development and
release builds use the same backend with different optimization budgets.
A native-only application can start, suspend, save, restore, resume,
raise, cancel and exit with no interpreter, compiler or LLVM installed.

No supported configuration has a JIT. Loading, restoring, calling a hot
function and handling a breakpoint never generate machine code. The
headings for prior mechanisms retain conformance links during migration.
For implementation order see [the core plan](../../../todo/planning/rewrite-core.md#phases).

### Handlers define the language

Declare each operation's meaning once. Its type rule, ownership effects,
exceptional edges and observable result constrain both execution paths.
Handlers implement these rules for the interpreter. Native selection
consumes typed operations directly. Test both against the language rules
and each other, including state after a failure.

### Static and dynamic values

The compiler knows types, declared effects, constant arguments and proven
aliases. Specialize with those facts. A value known only at run time
remains an operand. Dynamic dispatch calls the selected entry through a
checked signature. No operation assumes a receiver from prior executions.

### Specialization keys and termination

Use the declaration, concrete arguments, relevant facts and semantic
revision as the key. Bound expansion, reuse pending instances in recursive
groups and fall back to a general implementation when one exists. Report
a required specialization that cannot terminate at its request site.

### Frames virtualize by construction

An ordinary native call follows the target calling convention. Keep
temporaries in registers when possible. At a suspension boundary describe
only values needed to resume, including partially built results, aliases
and cleanup obligations. An inlined call preserves every logical frame
visible at that boundary. A value may be reconstructed only by a pure,
infallible recipe that preserves identity.

### Builder functions

Graph builders consume checked declarations and produce blocks with
typed parameters. Builders must preserve source attribution and forward
result destinations through calls. Remove the route that first reduces
the program to VM slots and then invokes handlers to rediscover the graph.

### Slow paths

Lower overflow, bounds errors, cancellation, failed admission and dynamic
calls to explicit edges or shared helpers. Entry to a helper obeys the
same ownership and resume rules as any other call. Even the least common
path in a native-only binary has a native implementation.

### Handler rules

Operation definitions state evaluation order, checked arithmetic, floating
point behavior, reads, writes, claims, cleanup and suspension. A handler
can use a different physical representation from a native instruction.
Neither can change error ordering, duplicate a store or skip a required
release. A new operation needs a verifier rule, native selection or a
helper, direct interpretation and differential coverage.

Verify a new operation on the working graph and after a portable
round trip. Reject a missing implementation, unknown required feature
or missing cleanup edge before running either executor. Serialized
tags stay independent of private dispatch indices. See the
[design lineage](typed-bytecode.md#design-lineage) for the choices
behind this boundary.

### Source layout and extension

Keep graph construction and verification target independent. Put target
selection, register allocation and encoding behind the
[backend interface](../../compiler/partial-evaluation-compiler/nupp-owned-backend.md#design).
Keep the interpreter in a separately selectable component. Select it
when packaging. Reject a runtime dependency on a component the package
omits before publishing a plugin or replacing code.

### Outputs

A native artifact contains code, constants, bindings and the portable
metadata its features need. A portable module contains verified IR and
may be compiled before deployment or interpreted. An application that
supports source plugins must also provide a way to check and lower source.

#### Specialized opcodes

The optimizer can replace a general operation with a proven specialization
in the IR. An interpreter can cache a resolved callee under its revision.
Invalidation discards the cache. No rewrite changes serialized program
identity or creates a second instruction set.

#### Stencils

Remove stencil generation and stitching from the product. This includes
development builds and plugin execution. Reopening that decision requires
a separate proposal with measurements of actual plugin workloads.

#### Tier 2

Move useful optimization passes to the build. Delete hot counters,
compilation queues, executable page writers and speculative entry points.
Offline profile data can guide layout and inlining. A profile cannot prove
a type, lifetime or control-flow fact.

#### Devirtualization

Call a known implementation directly when all reachable targets agree.
Account for imports, library versions and replacement in the dependency
graph. Otherwise use normal dispatch. A reload cannot invalidate existing
frames or leave an inlined caller with a stale assumption.

#### Ahead-of-time code

Use Nupp's own lowering for both fast builds and optimized releases. No
production path emits LLVM IR or relies on Clang for Nupp functions.
Platform tools can still assemble or link native dependencies. For
external comparison tools see [native code](../../../todo/compiler/native-code.md).

#### Comptime

A compiler can use the direct IR interpreter at build time. Its presence
in a tool imposes no runtime dependency on a native application. Count
deterministic work units, restrict host capabilities and serialize frozen
results by logical value. Include target inputs in the key when explicitly
requested by the program.

### Tiers by platform

| Package | Entry | Dynamic code |
| --- | --- | --- |
| Native only | Prebuilt native code | Compatible prebuilt modules where host policy allows |
| Native with interpreter | Prebuilt native code | Verified IR, interpreted directly |
| Interpreter host | Verified IR | Verified IR under the same admission rules |

A restricted host can ship a prebuilt interpreter. A native-only host
without a compatible prebuilt entry rejects the load explicitly. No
implicit compilation or silent fallback occurs. A future WebAssembly
target obeys the same rules.

### Tier-up

A hot function keeps its original execution mode. To speed up an
interpreted plugin, a producer can compile it ahead of time and ship an
authorized artifact. The loader checks its program identity, ABI and
required features before binding any entry.

### Deopt and recovery

There are no speculative exits. Use
[logical continuations](typed-bytecode.md#canonical-suspended-frame)
for suspension and restore. A native resume entry rebuilds live values
from the logical frame and jumps to the declared continuation. An
interpreter restores the same values into its own array. Neither executor
needs the other on a restore path.

### Debugging and profiling

Resolve source stops from logical IDs and per-artifact location maps.
Build debug code with sufficient observation points. If a value was
optimized away, reconstruct it safely or report it unavailable. Retain
old code for live frames on reload. Native-only hosts install compatible
prebuilt replacements or refuse the operation. Profiling never changes
execution mode.

### Deleted

Remove the separate VM instruction stream, duplicated lowering, speculative
guards, tier transitions and run-time code generation. Keep legacy readers
only for supported images and the pinned seed. Keep logical frame maps,
safepoints, cancellation, debugger metadata and snapshot tracking.

### Rejected alternatives

An interpreter-required restore would make the interpreter part of every
snapshot-capable binary. Saving physical native frames would bind a save
to a machine and an optimization level. Resume entries avoid both costs.

### Sources

See [native code](../../../todo/compiler/native-code.md) for packaging
and [portable snapshots](../../runtime/portable-snapshots.md) for recovery.
