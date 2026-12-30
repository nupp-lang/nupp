# Sharing decisions in Nupp

Two branches can ask different questions and still reach the same answer.
Nupp’s experimental native compiler builds a binary decision diagram
(BDD) so it can emit that answer once.

```nupp
export function same(x: integer, y: integer): integer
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
`ITE(P, A, B)` for the choice “if P then A else B.” Let P mean `x < 0`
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

## From graph to instructions

The [sign function](terminal.nupp) repeats `x < 0` as `0 > x` inside
the true branch. Taking the true cofactor removes the second question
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
| sign | 44 | 32 | 46 | 34 |
| same | 40 | 32 | 35 | 29 |
| boundary | 48 | 48 | 31 | 31 |

These are instruction bytes before development slot padding on the
[integer fixture](README.md#decision-sharing). They establish a size
change for those functions. They do not predict whole-compiler speed.

## Effects and ownership

Moving a test is safe here because reading integer operands and comparing
them cannot fail, suspend or change state. Moving a checked addition
across a guard could raise overflow on a path that previously skipped it.
The decision builder refuses framed bodies. It treats an ordinary tail
call as an opaque action and never evaluates a call to choose an edge.

The [frame encoder](../../src/compiler/edit/frame.nupp) shares cleanup
exits separately. Two overflows can report the same status but require
different work. An overflow after initializing one list element must
discard that prefix. An overflow after sealing the list must release
the completed object. The key includes status, ordered owners and
initialization progress. The [ownership experiment](closure.md#frame-and-exits)
checks both cases and cancellation.

Graph sharing ends with the function. Across edits the compiler caches
native fragments by declaration and the facts each declaration read.
A stable callee signature can preserve its caller’s code even when the
callee builds an entirely different decision graph.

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
all 256 truth tables over three symbolic predicates. It builds each
function in all six source orders and evaluates all eight input
assignments. That gives 1,536 graphs and 12,288 outcome checks.

For each truth table, the six graphs must have the same numbered nodes.
The test also checks strict ordering, distinct successors, unique nodes
and reachability. One source order forces all node hashes into one
bucket. Separate cases check budget exhaustion, branch polarity, shared
flags and native byte counts.

```bash
./bin/nupp test firstedittest --jobs=1
./bin/nupp run bench/first-edit/run.nupp
otool -tvV .nupp/edit_arm64.next.o
```
