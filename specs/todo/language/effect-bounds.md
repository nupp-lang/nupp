---
category: Language
---

# Effect bounds

A call through a callback or an interface member has the effects of what
it calls instead of unknown effects, wherever the checker can see every
implementation, and the generated API docs say what each export does. A
`switch` guard may only observe. The effect vocabulary describes the
language core, without the Lua terms the tables and metatables it modeled
leave behind.

```nupp
local function each<T>(items: Array<T>, visit: function(item: T): nil): nil
    for index = 0, #items - 1 do
        visit(items[index])
    end
end

@nosuspend do
    each(scores, function(score: integer): nil total = total + score end)   -- accepted
end
@nosuspend do
    each(scores, function(score: integer): nil coroutine.yield() end)       -- refused at the callback
end
```

## Requirements

- R1. A function's summary includes the effects of each parameter it
  calls, and a call site substitutes the argument's own summary for them.
- R2. A private or sealed interface is bounded, member by member, by the
  join of the summaries of the implementations that meet it in its module,
  and a call through a value of it has that bound's effects. A call through
  an exported unsealed interface or a function-typed value is unknown,
  apart from what `@nosuspend function` rules out.
- R3. An exported function's summary and a sealed interface's bounds are
  part of the module's interface and of its image.
- R4. The generated API docs state each export's inferred effects beside
  its signature, and `nupp lsp inspect` reports a symbol's effects as the
  working tree has them.
- R5. A `where` guard may read, allocate and panic, and has no other
  effect.
- R6. A contract has no `metatables` member, and `shapes` names only a
  length change of an `Array`, `Map` or `Set`.
- R7. A builtin's effects come from its resolved declaration, never from
  its name, and a trusted contract is written only on a `cdef`
  declaration.

## Design

### What is lost today

[Effect summaries](../../../docs/learn/language/effects.md) are inferred
for every visible function and propagate through resolved calls. A call the
checker cannot resolve widens the caller's summary to unknown, and a call
through a parameter, a function-typed field or an interface value is
unresolved. In the example above, `each` is unknown, so:

- no finite `@effects` contract can describe `each`;
- every `@noalloc`, `@noraise` and `@nosuspend` region refuses a call to
  it, whatever callback it is given;
- the discarded-result lint cannot judge it;
- whatever is passed to it is assumed to escape, so the lowering cannot
  place those values off the collected heap.

The only remedy today is `@nosuspend function` on the parameter, which
makes `each` reject every suspending callback rather than follow the one it
is given. A method call through an interface value, such as `shape:area()`,
loses its effects the same way.

Effects stay inferred. Authority, such as the clock, the filesystem or the
network, is explicit in the rewrite because it is handed in as a value, so
it is in the signature already. What is inferred is the rest: reads,
writes, allocation, suspension and panics, which the compiler consumes for
proofs and placement and a reader relies on only where a region says so.
No new syntax writes a bound.

### Callback effects

A call through a parameter does not widen the summary. It records the
parameter as a symbolic callee, the `calls` member that declared summaries
already carry, together with the arguments it passes:

```text
each: reads items, items[*]; calls visit(items[*])
```

At each call site the checker replaces `visit` with the summary of the
argument passed for it, mapping the callback's parameter paths through the
arguments `each` passes to it, then through the arguments the caller passes
to `each`. This is the parameter substitution path effects already get,
applied one level further. What the argument is decides what is
substituted:

| Argument | Substituted |
| --- | --- |
| A function literal or a resolved function | Its inferred summary |
| A parameter of the caller | Stays symbolic, so the caller's own callers substitute it |
| A member of a private or sealed interface | That member's bound |
| Anything else | Unknown, as today, except that a `@nosuspend function` value does not suspend |

A recursive group still converges to one fixed point. A callback that
`each` stores rather than calls escapes, as any stored argument does, and
the later call through that field or local has the effects its type
allows: unknown, or unknown except for suspension when the type is
`@nosuspend function`.

Every consumer of summaries sees the substituted effects: `@effects`
verification, the `@noalloc`, `@noraise` and `@nosuspend` regions, the
discarded-result lint and the escape facts that decide placement.

### Interface bounds

A call through an interface value has the effects of whichever
implementation is behind the value. The checker can name them all when
every implementation is in one module: a private interface is met only
there, and a
[sealed interface](../../../docs/learn/language/types/interfaces.md#sealed-interfaces)
only by types declared there. Each member's bound is the join of those
implementations' summaries, default methods included, and a call through a
value of the interface has the member's bound:

```nupp
sealed interface Shape
    area: function(self): f64
end

local record Circle is Shape
    radius: f64

    function area(self): f64
        return math.pi * self.radius * self.radius
    end
end

local record Square is Shape
    side: f64

    function area(self): f64
        return self.side * self.side
    end
end

@noalloc do
    total = total + shape:area()     -- accepted: no implementation allocates
end
```

The bound is inferred, so no implementation can exceed it. An
implementation that starts allocating widens the bound, and a region that
relied on it is reported at its call, naming that implementation. The
bound changes whenever an implementation's body does, and the incremental
checker invalidates the callers that observed it, as it does for any
summary.

An exported interface that is not sealed can be implemented in any
package, so no bound for it is knowable and a call through it stays
unknown, which is today's behavior and keeps every existing interface
valid. Sealing an interface is how its owner gives callers its effects. A
member declared `@nosuspend function` keeps its checked meaning on any
interface, and is the one guarantee an unsealed interface states.

### Interfaces and images

An exported function's summary already travels to its callers as an
incremental fact. A sealed interface's bounds join it, and both are written
to the image's interface section, which
[typed bytecode](../../design/planning/rewrite-core/typed-bytecode.md#image-format)
reserves for signatures with effect bounds, so a dependent build that has
only the image checks calls through them the same way.

### Effects in the API docs

A signature does not show inferred effects, so an export can start
suspending or allocating while its signature stays the same. `nupp doc`
prints each exported function's and each sealed interface member's
inferred effects beside its signature, in words:

```text
each(items: Array<T>, visit: function(item: T): nil): nil
    Reads items. Calls visit. No other effects.

read(path: string): bytes, FsError?
    External. Allocates. May suspend. May panic.
```

A summary the checker could not finish says so and names the first call it
could not follow. The generated docs are where a reader, or an agent, looks
up what a library function does, and the repository's agent guidance says
so. While editing, `nupp lsp inspect --json` reports the same summary for
the symbol at a position, computed from the working tree.

### Guards

A `where` guard on a `switch` arm is ordinary code today, so it may write,
suspend or call out:

```nupp
local label = switch sample do
    case is Measurement as m where record(m) -> "logged"
    case is Measurement as m where m.celsius > 100 -> "boiling"
    else -> "no sample"
end
```

When a guard has effects, which guards ran is observable, so the lowering
has to test guards one at a time in source order and cannot share a test
between arms, reorder them or build a decision tree. A guard that suspends
lets other code on the worker run between the guard and its arm, so the
arm cannot rely on what the guard tested.

A guard is held to a bound instead. It may read, allocate and panic. A
write of any path, a shape change, an escape, a suspension, an external
effect or a call with unknown effects is refused, reported at the guard
with the first effect found and the call that performs it:

```text
error: a `where` guard may not write `$capture[*]`: `record` writes it
```

The check reuses the summaries and the region machinery `@nosuspend`
already uses. A guard that needs an effect moves it into the arm.

### The Lua vocabulary

The effect model was built over tables and metatables, and edition 2
retires both. Three of its terms describe only them.

- **`metatables`.** Protocol methods are declared in their type and bound
  at compile time, so nothing can change a value's metatable. The member is
  refused in a contract, with a fix that deletes it.
- **`shapes` on tables.** An untyped table could gain and lose keys and
  move its array boundary. A record or struct has a fixed set of fields, so
  writing one is a `writes` fact only. `shapes` remains for the one change
  that is still a shape change: an `Array`, `Map` or `Set` growing or
  shrinking. `shapes` on any other path is refused.
- **Builtins by name.** The analysis recognizes `type`, `tonumber`,
  `select`, `rawequal`, `rawget`, `rawlen`, `ipairs`, `pairs`, `next`,
  `error`, `assert` and `coroutine.yield` by name, so a local of the same
  name can be mistaken for the builtin. Each builtin's effects come instead
  from its declaration: an intrinsic's contract is part of the compiler's
  table of intrinsics, keyed by the declaration's identity, and an ordinary
  library function is summarized from its body like any other. A local
  named `pairs` is an ordinary call.

A trusted contract states what the checker cannot see, which is foreign
code. The effects reference shows one on a bodyless `.d.nupp` binding, a
clock declared `@effects(external = true)`. That trust moves to the `cdef`
declaration of the foreign function, and a `.d.nupp` binding that names a
Nupp value is summarized from that value's body. An `@effects` contract on
a bodyless `.d.nupp` binding is refused.

### Built elsewhere

The language core's other effect changes have owners already.
[Incremental core](../compiler/incremental-core.md) interns effect paths
with the module's other names and keys them in the cache like any other
fact. [Collector and barrier](../runtime/collector-and-barrier.md)
adds `@nogc do ... end`, which admits allocation only where the lowering
places it off the collected heap, because placement is decided in the
lowering, not by the checker.

### Out of scope

Termination proofs are not part of this spec. Refinements are a fixed set
of built-in predicates with no user code inside them, comptime runs under
a fuel limit, and a proof would refuse ordinary loops to protect a case
that does not arise.

### Order

These are language features, which
[rewrite-core](../planning/rewrite-core.md#gates) holds until its
throughput gate passes, so the first task waits on that gate. Retiring the
Lua vocabulary also waits for edition 2 to be the only edition, since edition
1 modules still use tables and metatables.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_effect_bounds_calls["effect-bounds-calls Keep effects across indirect calls"]
    effect_bounds_gate["effect-bounds-gate Wait for the throughput gate"]
    effect_bounds_callbacks["effect-bounds-callbacks Substitute callback effects at call sites (R1)"]
    effect_bounds_interfaces["effect-bounds-interfaces Bound private and sealed interfaces (R2)"]
    effect_bounds_image["effect-bounds-image Carry summaries and bounds in images (R3)"]
    effect_bounds_docs["effect-bounds-docs Show inferred effects in docs and inspect (R4)"]
  end
  subgraph phase_effect_bounds_guards["effect-bounds-guards Hold switch guards to an observing bound"]
    effect_bounds_pure_guards["effect-bounds-pure-guards Refuse effectful guards (R5)"]
  end
  subgraph phase_effect_bounds_vocabulary["effect-bounds-vocabulary Retire the Lua effect vocabulary"]
    effect_bounds_vocabulary_retired["effect-bounds-vocabulary-retired Describe only the language core's effects (R6, R7)"]
  end
  spec_editions_and_migration[["spec editions-and-migration"]]
  effect_bounds_gate --> effect_bounds_callbacks
  effect_bounds_callbacks --> effect_bounds_interfaces
  effect_bounds_interfaces --> effect_bounds_image
  effect_bounds_image --> effect_bounds_docs
  effect_bounds_docs --> effect_bounds_pure_guards
  effect_bounds_pure_guards --> effect_bounds_vocabulary_retired
  spec_editions_and_migration --> effect_bounds_vocabulary_retired
```
<!-- /task-graph -->

## Tasks

- [ ] `effect-bounds-calls` Keep effects across indirect calls (**PHASE**)
  - [ ] `effect-bounds-gate` Wait for the throughput gate (**MANUAL**)
    - `core-throughput-measured` is ticked in
      `specs/todo/planning/rewrite-core.md` on `main`, or that spec is
      under `specs/done/`.
  - [ ] `effect-bounds-callbacks` Substitute callback effects at call sites (R1)
    - A direct call through a parameter records a symbolic callee instead
      of widening, and each argument kind in the design's table
      substitutes what the table says, in in-process tests.
    - The design's `each` example is accepted with a non-suspending
      callback and refused with a suspending one, naming the callback.
    - A stored callback's later call has its type's effects, and a
      recursive higher-order group converges.
    - The effects reference describes callback substitution.
  - [ ] `effect-bounds-interfaces` Bound private and sealed interfaces (R2)
    - A call through a private or sealed interface value has each
      member's joined bound, and the design's `Shape` example is accepted
      under `@noalloc` and refused, naming the implementation, once one
      `area` allocates, in in-process tests.
    - A call through an exported unsealed interface stays unknown, and a
      `@nosuspend function` member is checked as before, which the
      existing suites show.
    - The interfaces reference documents inferred bounds and sealing.
  - [ ] `effect-bounds-image` Carry summaries and bounds in images (R3)
    - A sealed interface's bounds are part of the module's interface fact,
      and both they and exported summaries are in the image's interface
      section, so a dependent build checks calls through them from the
      image alone, in an in-process test.
    - Changing an implementation's body invalidates only the callers that
      observed a bound it changed.
  - [ ] `effect-bounds-docs` Show inferred effects in docs and inspect (R4)
    - Door: one-way: `nupp lsp inspect --json` gains an `effects` field in its published schema, which tools parse.
    - `nupp doc` prints each exported function's and sealed interface
      member's effects in the design's words, including the first call an
      unfinished summary could not follow, in in-process tests.
    - `nupp lsp inspect --json` reports the symbol's summary from the
      working tree, and `--schema` describes it.
    - `AGENTS.md`'s language tools section says to read a library
      function's effects in the generated docs, and in `lsp inspect` while
      editing.
- [ ] `effect-bounds-guards` Hold `switch` guards to an observing bound (**PHASE**)
  - [ ] `effect-bounds-pure-guards` Refuse effectful guards (R5)
    - Door: one-way: refuses `where` guards that programs outside this repository write today.
    - A guard that writes, changes a shape, lets a value escape, suspends,
      has an external effect or makes an unknown call is refused with the
      first effect and its call, and one that reads, allocates or may
      panic is accepted, in in-process tests.
    - The diagnostic has an `explain` entry and the switch reference
      states the rule.
    - Every guard in `src/` and `tests/` passes the check.
- [ ] `effect-bounds-vocabulary` Retire the Lua effect vocabulary (**PHASE**)
  - [ ] `effect-bounds-vocabulary-retired` Describe only the language core's effects (R6, R7)
    - Depends on spec: `editions-and-migration`
    - Door: one-way: removes the `metatables` member and `.d.nupp` trusted contracts that packages outside this repository write.
    - A contract naming `metatables`, `shapes` on a path that is not an
      `Array`, `Map` or `Set`, or `@effects` on a bodyless `.d.nupp`
      binding is refused with a fix and an `explain` entry, in
      in-process tests.
    - A local named after a builtin is an ordinary call, and each builtin
      the design lists has its effects from its declaration, in
      in-process tests.
    - The effects reference describes only the remaining vocabulary, and
      its trusted contract examples are on `cdef` declarations.
