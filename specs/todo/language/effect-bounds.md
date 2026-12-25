---
category: Language
---

# Effect bounds

A call through a callback, a function-typed value or an interface member
has the effects of what it calls, or of a declared bound, instead of
unknown effects. A `switch` guard may only observe. The effect vocabulary
describes the language core, without the Lua terms the tables and
metatables it modeled leave behind.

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
- R2. A function type may carry an effect bound. A value fits the type only
  when its effects are within the bound, and a call through a value of
  that type has the bound's effects.
- R3. An interface member may carry an effect bound. A type satisfies the
  interface only when each member it supplies is within the member's
  bound, and a call through an interface value has the bound's effects.
- R4. A bound on an exported declaration is written, and is part of the
  module's interface and of its image. A private interface or function
  type without one is bounded by what meets it in its module. An exported
  one without one stays unbounded.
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
is given. A method call through an interface value, such as `reader:read(n)`
on a `Reader`, loses its effects the same way.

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
| A value of a bounded function type | The type's bound |
| Anything else | Unknown, as today |

A recursive group still converges to one fixed point. A callback that
`each` stores rather than calls escapes, as any stored argument does, and
has to fit the bound of wherever it is stored; the later call through that
field or local has that bound's effects.

Every consumer of summaries sees the substituted effects: `@effects`
verification, the `@noalloc`, `@noraise` and `@nosuspend` regions, the
discarded-result lint and the escape facts that decide placement.

### Bounds on function types

A function type may carry a complete effect contract:

```nupp
local type Visitor<T> = @effects(reads = {"item"}) function(item: T): nil
```

The bound is an upper limit with the same vocabulary and the same complete
upper bound meaning as `@effects` on a function. Paths are rooted at the
type's own parameters and at `$capture` for state a closure captures. A
value fits the type when its summary is within the bound, so a type with a
smaller bound is a subtype of one with a larger bound, and an unbounded
function type accepts every function. `@nosuspend function` keeps its
meaning: a bound on suspension alone, with every other effect allowed.

A call through a value of a bounded type has the bound's effects, where a
call through an unbounded one is unknown. A callback parameter with a
bounded type still follows its argument at a direct call site; the bound
limits what the argument may be.

### Bounds on interface members

An interface member takes the same annotation:

```nupp
export interface Reader
    @effects(reads = {"self"}, writes = {"self[*]"}, allocates = true, suspends = true)
    read: function(self, count: integer): bytes?
end
```

A type satisfies `Reader` only when its `read` is within the bound, checked
where a value meets the interface and at an `is Reader` declaration, as
`noYield` is checked today. A `read` that writes module state or calls a
`cdef` does not satisfy it. A default method an interface supplies is held
to its own member's bound. A call through a `Reader` value has the bound's
effects.

### Where bounds come from

Inference stops at exports, so an exported interface member or function
type that should carry a bound writes one. Without one it stays unbounded,
and a call through it is unknown, which is today's behavior and keeps every
existing interface valid.

A private interface or function type without a written bound is bounded by
the join of the summaries of everything that meets it in its module. The
bound changes when an implementation's body does, and the incremental
checker invalidates the callers that observed it, as it does for any
summary.

An exported bound is part of the module's interface fact and is written to
the image's interface section, which
[typed bytecode](../../design/planning/rewrite-core/typed-bytecode.md#image-format)
already reserves for signatures with effect bounds, so a dependent build
reads it without the source. Interfaces in `src/` gain written bounds as
their owners need them, once a seed that reads them is pinned.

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
    effect_bounds_function_types["effect-bounds-function-types Bound function types (R2)"]
    effect_bounds_interfaces["effect-bounds-interfaces Bound interface members (R3, R4)"]
    effect_bounds_image["effect-bounds-image Carry exported bounds in interfaces and images (R4)"]
  end
  subgraph phase_effect_bounds_guards["effect-bounds-guards Hold switch guards to an observing bound"]
    effect_bounds_pure_guards["effect-bounds-pure-guards Refuse effectful guards (R5)"]
  end
  subgraph phase_effect_bounds_vocabulary["effect-bounds-vocabulary Retire the Lua effect vocabulary"]
    effect_bounds_vocabulary_retired["effect-bounds-vocabulary-retired Describe only the language core's effects (R6, R7)"]
  end
  spec_editions_and_migration[["spec editions-and-migration"]]
  effect_bounds_gate --> effect_bounds_callbacks
  effect_bounds_callbacks --> effect_bounds_function_types
  effect_bounds_function_types --> effect_bounds_interfaces
  effect_bounds_interfaces --> effect_bounds_image
  effect_bounds_image --> effect_bounds_pure_guards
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
    - A stored callback is held to its field's bound, and a recursive
      higher-order group converges.
    - The effects reference describes callback substitution.
  - [ ] `effect-bounds-function-types` Bound function types (R2)
    - Door: one-way: `@effects` on a function type is syntax outside packages write.
    - A function fits a bounded type only within its bound, a narrower
      bound is a subtype of a wider one, and a call through a bounded
      value has the bound's effects, in in-process tests.
    - `@nosuspend function` behaves as before, which the existing suites
      show.
  - [ ] `effect-bounds-interfaces` Bound interface members (R3, R4)
    - Door: one-way: a member bound becomes part of an interface's public contract.
    - A type whose member exceeds the bound is refused where it meets the
      interface and at `is`, and a call through an interface value has the
      member's bound.
    - A private interface without a written bound is bounded by its
      module's implementations, and an exported one stays unbounded.
    - The interfaces reference documents member bounds.
  - [ ] `effect-bounds-image` Carry exported bounds in interfaces and images (R4)
    - An exported bound is part of the module's interface fact and the
      image's interface section, and a dependent build checks a call
      through it from the image alone, in an in-process test.
    - Changing an exported bound invalidates its dependents, and changing
      a private implementation's body invalidates only the callers that
      observed its bound.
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
