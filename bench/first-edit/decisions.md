# Sharing decisions and expressions in Nupp

Two branches can ask different questions and still reach the same answer.
Nupp’s experimental native compiler builds a binary decision diagram
(BDD) so it can emit that answer once.

```nupp
export function same(x: i64, y: i64): i64
    if x == y then
        return 5
    end
    if x >= 0 then
        return 5
    end

    return y
end
```

Take `x = 2` and `y = 9`. The source checks equality first, then the sign
of `x`. Once the compiler asks about the sign first, it can return 5
immediately. For `x = -2` and `y = -2`, the equality test still matters.
Both paths reach the same block of code that returns 5.

```mermaid
flowchart TD
    subgraph S["Source order"]
        A{"x == y"} -->|yes| B["return 5"]
        A -->|no| C{"x >= 0"}
        C -->|yes| D["return 5"]
        C -->|no| E["return y"]
    end
    subgraph R["Reduced graph"]
        P{"x < 0"} -->|yes| Q{"x == y"}
        P -->|no| T["return 5"]
        Q -->|yes| T
        Q -->|no| U["return y"]
    end
```

The two tests in the reduced graph ask Boolean questions. Each leaf describes
an action, such as returning an integer or transferring control to a
callee. This is a **multi-terminal BDD**. The compiler can share a leaf
even when the paths to it have different lengths.

## Shannon expansion

The [selector](../../src/compiler/edit/decisions.nupp) uses
`ITE(P, A, B)` for the choice “if P then A else B.” For signed integers, let P mean `x < 0`
and Q mean `x == y`. The second source test, `x >= 0`, takes the opposite
edge of P. The source therefore computes

```text
F = ITE(Q, 5, ITE(P, y, 5))
```

Shannon expansion asks what remains of F when a chosen predicate is
true and when it is false. Each remaining function is a *cofactor*.
Nupp orders signed less-than before equality, so it chooses P first.

| Assumption | Remaining choice | Reduced choice |
| --- | --- | --- |
| P is true | `ITE(Q, 5, y)` | `ITE(Q, 5, y)` |
| P is false | `ITE(Q, 5, 5)` | `5` |

Join those answers under P and the result is the reduced graph.

```text
F = ITE(P, ITE(Q, 5, y), 5)
```

This polarity rule depends on the type. With a floating-point NaN,
both `x >= 0` and `x < 0` are false. Negating the second would give the
wrong answer for the first. This selector accepts only signed integers.

One input benefits and another may do more work. If both numbers are
negative and equal, the source asks one question and the graph asks
two. A canonical order gives a predictable representation. Finding a
fast order for a workload is a separate optimization.

### The recursive step

For `ITE(P, A, B)`, `selectNode` chooses the earliest predicate V among
P and the roots of A and B. Terminals come last.

- If V is P, take the true cofactor of A and the false cofactor of B.
  The value of P already determines which child to use.
- If V precedes P, restrict both children to V true and recursively
  select P between them. Repeat for V false. Join the two results under V.

Only a child whose root tests V needs to change. Every predicate below
a later root comes later still, so V cannot occur there. This is why
`restrict` can return the child unchanged after one comparison.

## Canonical nodes

Canonicalization starts before interning. The [IR producer](../../src/compiler/edit/ir.nupp)
turns `0 > x` into `x < 0` and expresses `x >= 0` by swapping successors.
The selector orders equality operands so `x == y` and `y == x` have the
same identity. The order uses the comparison kind and operand identities.
Source offsets and the order in which a worker discovers predicates
cannot change it.

Two rules finish the reduction. A test with equal successors disappears.
A test with the same predicate and the same ordered successors as an
existing node reuses that node. This second operation is **hash-consing**.
A hash finds candidates. Equality of all three IDs decides whether to share.

Sharing can erase a whole branch. Suppose one arm of an earlier test
computes `ITE(x == y, 5, y)` and the other computes `ITE(y == x, 5, y)`.
After operand normalization, both arms refer to the same node. The
earlier test now has equal successors, so the compiler drops it. The
same two rules can repeat all the way back to the root.

The compiler keeps three tables while building one function.

| Table | Key | What a hit saves |
| --- | --- | --- |
| Atoms | Operation, type and representation, operands, call target if present | Rebuilding the identity of a test or terminal during recursion |
| Unique nodes | Atom ID, true successor, false successor | Allocating another copy of the reduced node |
| Computed choices | Predicate ID and the two input graphs to select between | Repeating a Shannon expansion |

The last two keys have the same shape and different meanings. A choice
whose input children start with earlier predicates can produce a node
rooted at a different predicate. Its computed entry points to that
result. The unique table records the actual node that survived reduction.

Each computed key packs three disjoint 20-bit fields. The builder checks
that the IDs fit. After reduction it walks the root in a fixed true-child,
false-child, parent order. This removes discarded intermediate nodes and
assigns deterministic IDs. A dead predecessor can no longer influence
the native comparison flags at a join.

### The guarantee

Fix the predicate order and terminal identities. A constant function has
one leaf. For a nonconstant function, its earliest relevant predicate
determines the root. Each cofactor has fewer remaining predicates and
therefore has a unique reduced graph by the same argument. Equal children
would make that predicate irrelevant. Otherwise the unique table gives
those children and their predicate one parent.

This argument treats predicates as Boolean inputs. For example, the
selector can recognize a repeated `x < 0`. It does not infer that
`x < 0` rules out `x == 0`. A function also has a budget of 8,192 work
units and 2,048 intermediate nodes. If either runs out, the compiler
selects the original verified decisions. That fallback preserves the
answer without promising a canonical graph.

### When the graph grows

Consider `(a1 and b1) or (a2 and b2) or … or (an and bn)`. Testing each
pair together takes a linear number of nodes. Testing every a before
any b leaves a different question for each subset of the a inputs
that was true. For example, if only a1 and a3 were true, the remaining
question is `b1 or b3`. There are 2ⁿ such subsets. Even a graph that
fits the work budget can cost more code than the source.

The [selector](../../src/compiler/edit/selection.nupp) compares actual
instruction bytes before padding. For a surviving decision it emits
both layouts, including flag reuse and branch widths. The compiler keeps source
order on a tie. An extra comparison on a hot path would buy no space. In the test case below,
sign first would duplicate equality, so both targets keep source order.

```nupp
if x == y then return 1 end
if x < 0 then return 2 end
return 3
```

The reduced graph remains canonical for the chosen order. The emitted
machine code can depend on the original control flow when the size check rejects it.

## From graph to instructions

The [fixture](terminal.nupp) calls its first function `sign` because
it branches on the sign of x. Its positive arm returns x unchanged.
For example, `sign(9)` returns 9. The negative result is a sentinel
that the edit benchmark changes.

```nupp
local function sign(x: i64): i64
    if x < 0 then
        if 0 > x then
            return -7
        else
            return 99
        end
    end
    if x == 0 then
        return 0
    end

    return x
end
```

The inner `0 > x` repeats `x < 0`. Taking the true cofactor removes the second question
and its unreachable `return 99`. The remaining sign and equality tests
compare the same operands. On ARM64 both branches read the flags
set by one comparison.

```asm
cmp   x0, #0
b.lt  negative
b.eq  zero
ret
```

The [native selector](../../src/compiler/edit/native.nupp) reuses flags
at a join only if every incoming path establishes the same comparison.
That check depends on the instructions and the registers. It belongs
after graph reduction. In `same`, the branch for equal inputs jumps
back to the already emitted `return 5`. Here is the ARM64 code with
labels in place of addresses.

```asm
    cmp   x0, #0
    b.lt  check_equal
five:
    mov   x0, #5
    ret
check_equal:
    cmp   x0, x1
    b.eq  five
    mov   x0, x1
    ret
```

| Function | ARM64 before | ARM64 after | x64 before | x64 after |
| --- | ---: | ---: | ---: | ---: |
| sign | 44 | 32 | 34 | 26 |
| same | 40 | 32 | 27 | 21 |
| boundary | 48 | 48 | 27 | 27 |

Both x64 columns use short local jumps where they fit. A two-byte
conditional branch can reach from −128 to +127 bytes relative to its
end. A six-byte branch handles longer distances. The encoder recalculates
offsets after widening, including those of transfers to other functions.
The linker patches whole function slots, so it need not reserve the
long form for every local edge.

`boundary` returns −9,223,372,036,854,775,807 if `x <= y` and
9,223,372,036,854,775,807 otherwise. It has one decision and two
different leaves. Sharing saves nothing there.

These are instruction bytes before development slot padding on the
[integer fixture](README.md#decision-sharing). They establish a size
change for those functions. They do not predict whole-compiler speed.

## Effects and ownership

A movable test must be pure and total. Its operands must also be
available at the new position. The current selector uses parameters
and integer literals, which it can materialize anywhere. A computed
value would need a definition that dominates the new test, meaning
every path to the test passes through that definition. A value computed
only inside one branch fails this condition at the root. Moving a checked addition
across a guard could raise overflow on a path that previously skipped it.
The decision builder refuses framed bodies. It treats an ordinary tail
call as an opaque action and never evaluates a call to choose an edge.

The [frame encoder](../../src/compiler/edit/frame.nupp) shares cleanup
exits separately. Two overflows can report the same status but require
different work. An overflow after initializing one list element must
discard that prefix. An overflow after sealing the list must release
the completed object. The compiler interns ordered tails by owner,
initialization progress and successor. After removing private storage,
it can share a [cleanup record](ownership.md) by status and both counters.
The overflow site travels separately. The ownership experiment checks
both cases and cancellation.

Graph sharing ends with the function. Across edits the compiler caches
native fragments by declaration and the facts each declaration read.
A stable callee signature can preserve its caller’s code even when the
callee builds an entirely different decision graph.

## Sharing expressions with an e-graph

A BDD asks which action follows a sequence of tests. An
[e-graph](https://arxiv.org/abs/2004.03082) records several ways to
compute a value. The [arithmetic fixture](values.nupp) shows why the
distinction matters.

```nupp
export function difference(x: i64, y: i64): i64
    local doubled = x * 2
    local left = doubled + y
    local repeated = x + x
    local right = y + repeated

    return left - right
end
```

1. For signed checked multiplication, `x * 2` gives the same result
   and overflows on exactly the same inputs as `x + x`. The
   [e-graph](../../src/compiler/edit/egraph.nupp) retains both forms
   in one equivalence class.
2. Rebuilding the index replaces each child ID by its class representative.
   Equal child classes make otherwise identical parent expressions equal
   too. This is congruence. Commutativity of addition then puts `left`
   and `right` in the same class.
3. Subtracting equal values gives zero. Returning zero immediately
   would lose two observable failures. Doubling the maximum integer
   overflows. With `x = 1` and `y` the maximum integer, doubling succeeds
   and the addition overflows.
4. The [extractor](../../src/compiler/edit/expressions.nupp) visits
   operations in source order. It picks checked addition for doubling,
   checks the sum with y and reuses those successful results. Only then
   can it return zero.

Both graphs use the same [hash-consing implementation](../../src/compiler/edit/cons.nupp).
Each builder owns a separate table and releases it after selection.
The BDD keys a predicate and two successors. The e-graph keys an
operation and two operand classes. A collision always requires a full
key comparison. Merging classes changes keys, so the e-graph rebuilds
its index until the rules find no more equalities or a limit intervenes.

Commutativity allows the compiler to exchange the two operands of a
checked addition. Regrouping additions is unsafe. For the largest signed
integer M, `(M + 1) + -1` overflows at the first addition. In
`M + (1 + -1)`, the inner addition gives zero and the result is M.
The e-graph has no rule for associativity.

The extractor favors available values, then constants, then cheaper
operations with available operands. Its costs are local preferences.
They cannot establish a globally optimal program. The native selector
also compares encoded sizes. An arithmetic region ends at a load,
store, ownership operation or suspension. A region has at most 256 nodes
and eight rounds. The function has 8,192 work units. Exhaustion restores
the verified input.

On this fixture, the original seven IR operations become four.
The ARM64 function shrinks from 200 to 120 instruction bytes.
The x64 function shrinks from 303 to 188. In the ARM64 object,
the two `adds` instructions at offsets `0x418` and `0x430` each have
a `b.vs` branch to the same overflow exit at `0x460`. The driver checks both
layouts on seven inputs per target, including the last successful
double on either side of zero and both overflow sites.

### Which operation failed?

Both branches reach one cleanup exit. Each passes the byte position
of its original operator in a scratch register, x10 on ARM64 or rcx
on x64. Only the failure path stores it in the frame. The location
is relative to the declaration, so inserting a line before a function
leaves its native fragment reusable. The [session](../../src/compiler/edit/session.nupp)
resolves the position in the current source and follows unconditional
tail calls to the declaring function.

For example, the first `adds` implements a multiplication. Calls with `(max, 0)`
and `(1, max)` respectively give these diagnostics.

```text
3:23: integer overflow in difference at '*'
4:26: integer overflow in difference at '+'
```

Inserting a blank line before the declaration moves the first report to
`4:23`. The instruction bytes stay the same.

Today the two passes handle different regions. Feeding simplified
expressions into predicates will require the same availability and
failure checks described above. Sharing whole functions would also
require compatible calling conventions and relocations, preserved
observable function identities and a size win after any extra jumps.
The current encoder already shares compatible cleanup exits within
a function.

## How often can the compiler use either pass?

This historical survey predates the edition change. It measures optimization
opportunities in the old sources. Language coverage follows the adopted specs.

The [archived survey](https://github.com/nupp-lang/nupp/blob/e6edc27d86bdaed2582dc3d6f0474d5339cb9acb/bench/first-edit/survey.nupp) measured the source of the bootstrap compiler
on the MacBook Pro at commit `0e97568f978ed3147a6fbbf89bb4f8210a89c47a`.
Its catalog lists 1,156 modules. Of those, 1,144
have Nupp source paths, four use Lua and eight lack source locations.
The survey also ran over the wider repository source set, excluding
the experiment and declaration files. The second row includes most of
the first. They are separate measurements.

| Source set | Function bodies | Accepted | BDD | E-graph | Native bytes saved |
| --- | ---: | ---: | ---: | ---: | ---: |
| Bootstrap compiler | 19,620 | 2 | 0 | 1 | 0 |
| Repository source | 24,925 | 4 | 0 | 2 | 0 |

The bootstrap parser locates function bodies, including nested ones.
The survey gives each one a fresh name, keeps its parameters and body
and submits it alone to the replacement parser and checker. This
excludes functions that need an import, a captured variable, a caller
context or a type declared elsewhere. It also excludes code outside
the supported syntax. Counts for each pass require an actual comparison
or arithmetic operation. A function that just returns its input counts
in the accepted column only.

The two compiler functions are [layoutOf](../../src/nupp/core/nativeprogram.nupp#L259)
and [widened](../../src/nupp/runtime/core/hostc.nupp#L21). They compile
to 96 bytes on ARM64 and 146 on x64, before and after selection. Their
bodies differ. No identical-function merge is available. In the wider
set, a [second identity function](../../src/nupp/core/lowering/own/typed/trial.nupp#L76)
matches `widened`. Dropping its entry would save four bytes. Keeping a
distinct address with a direct jump costs four bytes on ARM64 or five
on x64, so the estimated net saving is zero on both targets.

### What the full bootstrap image tells us

The existing compiler carries 19,948 non-module instruction streams.
Comparing their bytes finds 1,567 repeat copies totaling 618,720 of
28,120,752 instruction bytes. Requiring no call sites and matching the
kind, signature, effect, value count, landing flag and constant words
leaves 569 repeat copies totaling 79,312 bytes. These are candidates
for sharing instruction storage. Function identity, environments and
debug records can still differ.

The executable catalog and the source tree count different things.
A source function can produce several executable records. The image
figures describe the bootstrap format. Only the accepted source bodies
have replacement native byte counts. There is too little coverage to
rank the three native optimizations across the compiler.

The survey depended on the old parser and its private image format.
For current module coverage, use the [bootstrap census](bootstrap.nupp).
It resolves imports and measures complete modules.

## The connection to Smithy

Smithy endpoint rules and Nupp integer branches both select among
several results. Smithy’s [BDD builder](https://github.com/smithy-lang/smithy/blob/3109c8e7815d26375dc8f123afc6edff31f8defc/smithy-rules-engine/src/main/java/software/amazon/smithy/rulesengine/logic/bdd/BddBuilder.java#L369-L420)
uses Shannon expansion, a unique table and a separate computed table.
Its [triple keys](https://github.com/smithy-lang/smithy/blob/3109c8e7815d26375dc8f123afc6edff31f8defc/smithy-rules-engine/src/main/java/software/amazon/smithy/rulesengine/logic/bdd/UniqueTable.java)
informed Nupp’s use of integer IDs in the recursive step.

Smithy can complement a Boolean subgraph with a signed reference. An
integer result or a call has no Boolean complement. Nupp normalizes the
polarity of each comparison by exchanging its exits. Smithy also uses
[dependency-aware ordering](https://github.com/smithy-lang/smithy/blob/3109c8e7815d26375dc8f123afc6edff31f8defc/smithy-rules-engine/src/main/java/software/amazon/smithy/rulesengine/logic/bdd/InitialOrdering.java)
and [sifting](https://github.com/smithy-lang/smithy/blob/3109c8e7815d26375dc8f123afc6edff31f8defc/smithy-rules-engine/src/main/java/software/amazon/smithy/rulesengine/logic/bdd/SiftingOptimization.java).
Nupp currently fixes the order to bound the cost of an edit.

## Checking the claim

The [graph test](../../tests/compiler/ir/firstedittest.nupp) generates
all functions over three symbolic predicates for two terminal sets.
There are eight assignments. With k possible leaves each assignment
chooses one of k outcomes, giving k⁸ functions. Each runs in six orders.

| Available leaves | Functions | Graphs | Outcome checks |
| --- | ---: | ---: | ---: |
| 2 | 256 | 1,536 | 12,288 |
| 3 | 6,561 | 39,366 | 314,928 |

For each truth table, the six graphs must have the same numbered nodes.
The test also checks strict ordering, distinct successors, unique nodes
and reachability. One source order forces all node hashes into one
bucket. Separate cases check budget exhaustion, branch polarity, shared
flags and native byte counts.

The arithmetic test runs 14 expression patterns on all 256 pairs of
signed four-bit inputs, checking the result or overflow after each
extraction. Three more sets of 256 check constant folding for addition,
subtraction and multiplication. These 4,352 cases exercise the actual
rewrite rules against an independent four-bit evaluator. They leave
the full 64-bit domain to boundary tests and the reasoning behind each
rule.

The [native driver](run.nupp) compares 25 probes on each target with
independently computed answers, with sharing off and on. These include equal negatives, both
signed extremes and reversed pairs. The arithmetic checks cover success
and overflow, including a failure after successful doubling.

```bash
./bin/nupp test firstedittest --jobs=1
./bin/nupp run bench/first-edit/run.nupp
otool -tvV .nupp/edit_arm64.next.o
otool -tvV .nupp/edit_arm64_values_on.next.o
```
