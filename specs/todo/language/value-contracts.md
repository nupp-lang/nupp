---
category: Language
---

# Value contracts

A fact the compiler proves in one function reaches the functions it calls
and the functions that call it. Inside a file it travels by inference. At
an export it travels by a contract the author writes: what callers must
pass, and what a successful return gives back. A fact the compiler cannot
prove is enforced when the function is entered or is a compile error,
never an assumption.

```nupp
@ensures(result == nil or (0 <= result and result < #xs))
export function find(xs: Span<i64>, key: i64): i64?
    for i in range(#xs) do
        if xs[i] == key then
            return i
        end
    end
    return nil
end

@requires(0 <= i and i < #xs)
@noraise
export function at(xs: Span<i64>, i: i64): i64
    return xs[i]
end

local i = find(xs, key)
if i ~= nil then
    return at(xs, i)        -- proved: no check at the call or in `at`
end
```

The contract on `find` promises a usable index on a hit. It does not say
the element equals the key, and a `find` that always returns nil meets it.
In `at`, the caller owns the precondition and the body owns the claim that
a valid call cannot panic.

All of this is built in the new compiler, under `src/compiler/edit`, on the
[bounds pass](../../../src/compiler/edit/bounds.nupp). It uses no external
or embedded solver.

## Requirements

- R1. A function with no contract keeps every bounds proof it has. No
  optimization depends on an annotation.
- R2. An `assert` whose comparisons are all proved from the facts that
  reach it is removed. Each operand keeps its own failures, effects,
  evaluation order and source positions.
- R3. A call's summary says, for each collection it is passed, whether the
  callee only reads it, may replace elements, or may change its length.
  The summary is inferred, and an export's is part of its signature fact.
- R4. A fact names the collection it is about and that collection's
  version. A read keeps every fact. An element write ends facts about
  contents and keeps length facts. A length change through any alias ends
  both, except that growth keeps a strict upper bound on an index.
- R5. A private function whose callers are all in its file has its entry
  facts inferred from them. An exported function has only the facts its
  contract states.
- R6. `@requires(predicate)` and `@ensures(predicate)` are written on a
  function declaration. Repeated lines are joined by `and` in source
  order, short-circuiting.
- R7. A predicate is built from comparisons, `and`, `or`, `not`, `#`,
  integer `+`, `-` and `*`, explicit nil tests, parameters, and in
  `@ensures` the results and `old(expression)`. It is executable and
  total: it calls nothing and has no effect.
- R8. Each part of a predicate is proved defined under the parts before
  it, with the language's checked arithmetic and evaluation order. A
  predicate that can trap is refused at the declaration.
- R9. `result` names the single result inside `@ensures`. Several results
  are bound by a short function, `@ensures(|lo, hi| -> lo <= hi)`. A
  parameter named `result` on a function with `@ensures` is a diagnostic.
- R10. `old(expression)` is the value of an integer expression at entry.
  `old` of a value that is not an integer is refused.
- R11. At a call, every argument is evaluated once in language order, and
  the precondition is then tested on those values.
- R12. A function with `@requires` has a checked entry and an unchecked
  entry. An indirect, dynamic or foreign call, and a direct call whose
  precondition is not proved, uses the checked entry. A failed check is a
  panic at the call's position. Only a direct call the compiler proved
  uses the unchecked entry.
- R13. `@ensures` is an obligation at each successful return, after the
  last mutation the caller can see, cleanup included. It says nothing
  about an error return or a panic. An `@ensures` that is not proved is a
  check at that return.
- R14. Inside a `@noraise` function, an unproved obligation is a compile
  error, and so is one anywhere under `nupp check --deny unproved`.
- R15. A caller's proof depends on a callee's signature, contract and
  summary, and never on its body.
- R16. Preconditions that the compiler can show contradict each other are
  a warning, reported apart from the case where it cannot tell.
- R17. Every obligation is recorded as proved, enforced at run time,
  trusted or unsatisfied, with its source span, the collection version,
  its dependencies and the reason. `nupp check --proofs` reports them, and
  reports an exhausted work budget apart from a failed proof.
- R18. A verified build, one under `--deny unproved`, replays the evidence
  for every proved obligation against the typed declaration and the
  imported contracts, cached evidence included. Evidence that fails replay
  rejects the optimized output, and a cache entry with a changed premise
  is a miss.
- R19. A contract on a `cdef` declaration is refused.

## Design

### What exists

The bounds pass holds, per function, a range for each integer value, the
collection a length belongs to, whether a value is below a current length,
and a margin below it. It revisits loop back edges, works under a fixed
budget (`capacity.WORK`), and records a `refinement.Proof` for each check
it removes, which
[`boundscheck.nupp`](../../../tests/compiler/ir/boundscheck.nupp) rechecks
independently. It starts every function with no entry facts.

An `assert` lowers to `flow.ASSERT` operations that refine the facts after
them. `bounds.failure` counts every one as a possible failure and
`bounds.reduce` removes none.

`session.nupp` keeps three inferred bits per function (has a frame, fails,
suspends) and a `safeCalls` table, so a call to a function that cannot fail
is not a failure. `noRaiseBorrow` in
[`borrowcases.nupp`](../../../tests/compiler/ir/borrowcases.nupp) shows
that bit crossing a module boundary. No value fact crosses a call. Most
ordinary calls reset the length of every array the callee could reach.

`source.nupp` parses one annotation, `@noraise`, and `session.nupp`
rejects a possible failure in such a function.

### Assertions

`bounds.step` already knows, at a `flow.ASSERT`, the ranges and length
relations of both operands. When they decide the comparison, the pass
records a proof for it as it does for `flow.BOUNDS`, `bounds.failure`
skips it, and `bounds.reduce` drops it. The operands were lowered before
the comparison and stay. The proof record gains the comparison and the
facts that decided it, and the independent checker learns to recheck it.

### The write boundary

A function's summary gains, for each collection parameter, one of three
levels: reads, writes elements, changes length. It is the join over the
body's operations and its calls, to a fixed point within a file, and an
export's levels are part of the signature fact beside its three bits. An
unresolved or foreign callee is the top level for everything it is passed.

At a call the pass applies the callee's levels in place of the blanket
reset. Aliases keep the rule the pass has: a length change to one array
parameter may be a length change to every other array parameter that can
alias it.

### Facts across direct calls

For a private function whose every caller is a direct call in the same
file, the entry state is the join of its callers' argument facts, computed
after the callers' own facts. A function whose address is taken, or that
recurses, starts with no entry facts. For an exported function the entry
state is what its `@requires` lines say.

A fact carries the owner it is about and a version that a resize or a
replacement advances. At a call, argument facts are translated to the
callee's parameters, and result facts back to the caller at the versions
that hold after the call.

### Contract syntax

`@requires` and `@ensures` are annotations on a function declaration, in
any order with `@noraise` and before `export`, as `@noraise` is today. A
predicate parses as an ordinary expression and is refused outside the
forms in R7. It lowers to the comparisons an `assert` lowers to.

A part of a predicate the pass has no fact for, such as an equality of two
lengths, is legal: it is enforced at run time and reported as enforced.

### Entries

The checked entry evaluates the `@requires` lines in order and panics at
the first false one, then falls into the unchecked entry. It is emitted
only when something can reach it. A function value, an interface method
and an export always can. A proved direct call jumps to the unchecked
entry, so `at` above compiles to one load.

### Postconditions

The body is analyzed with the `@requires` facts at entry. At each `return`
the `@ensures` lines are obligations on the returned values. `old(#xs)` is
one integer saved at entry, and only when a check that reads it remains.

A return whose error slot holds an error is not a successful return and
owes nothing.

At a call the pass:

1. evaluates the arguments;
2. treats the callee's `@requires` as obligations on them, and records
   each as proved or enforced;
3. applies the callee's write boundary to the caller's facts;
4. adds the callee's `@ensures` as facts about the results.

A conditional postcondition such as `result == nil or result < #xs`
becomes the fact `result < #xs` on the edge where the caller has narrowed
`result` to non-nil.

### Diagnostics and the report

A caller that cannot prove a precondition and a body that cannot prove a
postcondition are different diagnostics with different positions. Each
says what was needed, what is known, and where a fact was lost, or that
the work budget ran out. A counterexample is shown only when a bounded
replay in the IR evaluator satisfies the entry assumptions and reaches the
same obligation. Replay is skipped for a function with external calls,
effects or a loop it cannot bound. A fix may add a local `assert`. No fix
adds or strengthens a `@requires` on an export.

`nupp check --proofs` lists each obligation with its state. A proof that
rests on a trusted input names it. An allowlist never turns a run-time
check into a proof.

### Incremental builds

An export's contract and summary are part of its signature fact. Editing a
body re-proves that function, and its callers only when its summary
changed. Editing a contract re-proves the function and the callers that
read the contract. Inferred entry facts (R5) stay inside one file, so a
caller's edit re-proves at most the private functions of that file.

### Out of scope

- Difference constraints between two values or two lengths, and ranges for
  `*`, `//` and `%`. Until they exist an equality of two lengths is
  enforced, never proved.
- Loop invariants and `@decreases`, and with them the proof that a binary
  search's midpoint is in range.
- Termination of functions, record and struct invariants, spec-only
  functions, quantifiers and facts about an element's value.
- Error contracts, contracts on function types and interface methods,
  trusted contracts on foreign declarations and `assume`.
- Proofs for computed reads in GPU kernels, which
  [GPU lowering](../compiler/gpu-lowering.md) owns and builds on the facts
  here.
- Facts across a suspension. The pass keeps every check in a function with
  a wait point.

## Open questions

- Whether a short function parses as an annotation argument (R9).
- Where the check of an unproved `@ensures` reports: the `return`, or the
  declaration.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_value_contracts_asserts["value-contracts-asserts Discharge ordinary assertions"]
    value_contracts_assert_proofs["value-contracts-assert-proofs Remove an assertion its facts prove (R1, R2)"]
    value_contracts_assert_diagnostics["value-contracts-assert-diagnostics Say why an assertion stays in @noraise"]
  end
  subgraph phase_value_contracts_calls["value-contracts-calls Carry facts across direct calls"]
    value_contracts_write_boundary["value-contracts-write-boundary Infer what a call writes (R3, R4)"]
    value_contracts_entry_facts["value-contracts-entry-facts Infer entry facts for private functions (R5)"]
    value_contracts_report["value-contracts-report Report every obligation (R17)"]
    value_contracts_replay["value-contracts-replay Replay evidence in a verified build (R18)"]
    value_contracts_edits["value-contracts-edits Model the incremental cases (R15)"]
  end
  subgraph phase_value_contracts_syntax["value-contracts-syntax Write contracts on functions"]
    value_contracts_predicates["value-contracts-predicates Parse and check contract predicates (R6 to R10, R16, R19)"]
    value_contracts_at["value-contracts-at Checked and unchecked entries (R11, R12, R14, R15)"]
    value_contracts_find["value-contracts-find Prove and use postconditions (R4, R13)"]
    value_contracts_strict["value-contracts-strict Refuse unproved obligations where required (R14)"]
  end
  value_contracts_assert_proofs --> value_contracts_assert_diagnostics
  value_contracts_assert_diagnostics --> value_contracts_write_boundary
  value_contracts_write_boundary --> value_contracts_entry_facts
  value_contracts_entry_facts --> value_contracts_report
  value_contracts_report --> value_contracts_replay
  value_contracts_replay --> value_contracts_edits
  value_contracts_edits --> value_contracts_predicates
  value_contracts_predicates --> value_contracts_at
  value_contracts_at --> value_contracts_find
  value_contracts_find --> value_contracts_strict
```
<!-- /task-graph -->

## Tasks

Every acceptance test is an in-process test under `tests/compiler/ir/`,
over `workspace.refresh` and `workspace.edit`, as
[`borrowcases.nupp`](../../../tests/compiler/ir/borrowcases.nupp) is
written.

- [ ] `value-contracts-asserts` Discharge ordinary assertions (**PHASE**)
  - [ ] `value-contracts-assert-proofs` Remove an assertion its facts prove (R1, R2)
    - `assert(i >= 0 and i < #xs)` after a guard that proves both is
      removed, and a `@noraise` function holding it compiles.
    - An assertion the facts do not decide stays, and fails at run time
      at its own position with its own message.
    - An operand that can trap keeps its trap and its position when the
      comparison is removed.
    - The independent checker rechecks each removed assertion against the
      original graph and refuses a forged proof.
    - A function with no assertion compiles to the same code as before.
  - [x] `value-contracts-assert-diagnostics` Say why an assertion stays in `@noraise`
    - The rejection names the comparison, the facts known at it and the
      missing fact, or says that the work budget ran out.
- [ ] `value-contracts-calls` Carry facts across direct calls (**PHASE**)
  - [ ] `value-contracts-write-boundary` Infer what a call writes (R3, R4)
    - After a call to a function that only reads `xs`, `xs[i]` keeps its
      proof in a counted loop.
    - After a call that replaces an element, length facts hold.
    - After a call that can change a length through any alias, the check
      returns, and growth alone keeps `i < #xs`.
    - An imported function's levels come from its signature fact with no
      read of its body.
  - [ ] `value-contracts-entry-facts` Infer entry facts for private functions (R5)
    - A private `at(xs, i)` called only from counted loops has no check,
      and `@noraise` on it is accepted.
    - Adding a caller that passes user input brings the check back and
      rejects the `@noraise`, naming that caller.
    - A function whose address is taken, or that recurses, has no entry
      facts.
  - [ ] `value-contracts-report` Report every obligation (R17)
    - `nupp check --proofs --json` has a schema, and a test covers the
      proved, enforced and unsatisfied states and an exhausted budget.
    - Each record holds the obligation, its source span, the collection
      version, its dependencies and the reason.
  - [ ] `value-contracts-replay` Replay evidence in a verified build (R18)
    - Evidence that fails replay rejects the optimized output.
    - A cached proof whose premise changed is a miss.
    - The added build time on the compiler's own sources is recorded in
      the PR.
  - [ ] `value-contracts-edits` Model the incremental cases (R15)
    - Two modules with one call edge and a small collection: every
      sequence of callee edits up to a fixed length, including a resize
      and a changed summary, gives the same result as a clean build. A
      failure keeps its shortest edit sequence.
- [ ] `value-contracts-syntax` Write contracts on functions (**PHASE**)
  - [ ] `value-contracts-predicates` Parse and check contract predicates (R6 to R10, R16, R19)
    - Each refusal in R7 to R10 and R19 has a positioned diagnostic.
    - Contradictory preconditions are a warning at the declaration.
    - A function with no contract compiles to the same code as before.
    - The language reference documents both annotations.
  - [ ] `value-contracts-at` Checked and unchecked entries (R11, R12, R14, R15)
    - An imported `at(xs, i)` with `@requires(0 <= i and i < #xs)` has
      one unchecked body.
    - A call in a counted loop has zero checks, and a call on user input
      has one.
    - A call from an unproved site under `@noraise` is rejected.
    - A callback through a type that carries no proof uses the checked
      entry.
    - A later argument that resizes an earlier one reaches the check, and
      a failed precondition panics at the call's position after every
      argument has been evaluated.
    - A body edit that keeps the interface re-runs no caller proof, and
      changing the required upper bound rechecks exactly the affected
      callers.
    - Code bytes and check counts are recorded for arm64 and x86-64.
  - [ ] `value-contracts-find` Prove and use postconditions (R4, R13)
    - A successful `find` result indexes `xs` directly after the nil
      guard with no check.
    - A possible shrink through an alias between the call and the use
      brings the check back.
    - A write that replaces an element and keeps the length keeps the
      bounds proof.
    - The reason is emitted for each of those outcomes.
    - A `find` that always returns nil meets the contract, and the test
      says so, as a record of what the contract does not promise.
  - [ ] `value-contracts-strict` Refuse unproved obligations where required (R14)
    - `nupp check --deny unproved` fails on an enforced obligation and
      names it.
