---
category: Language
---

# If expressions

An `if` gives a value where a value is expected. It replaces the ternary
`c ? a : b`, which Nupp does not have.

```nupp
local grown = if needed > doubled then needed else doubled end
local sign = if a == b then 0 elseif a < b then -1 else 1 end
```

## Requirements

- R1. `if c then a else b end` is an expression wherever an operand may
  stand. Each arm is one expression.
- R2. An `if` expression has an `else` arm, so it always has a value.
- R3. An `if` that starts a statement is the statement. No lookahead decides
  between the two.
- R4. `c ? a : b` is refused with a message that writes the `if` form.
- R5. Nothing here is added to the old compiler under `src/nupp/compiler`.

## Design

### The form

```abnf
simpleexp =/ ifexp
ifexp     = "if" exp "then" exp
            *("elseif" exp "then" exp)
            "else" exp
            "end"
```

- A condition follows the rule for every condition: a `boolean` or an
  optional.
- The type of the expression is the join of its arms' types, as for a
  `switch` expression. An arm narrows by its condition as a statement arm
  does.
- Only the arm that is chosen is evaluated.
- A missing `else` is an error that says to write `else nil`.
- The form is closed by `end`, so it has no precedence:
  `x + if c then 1 else 2 end` reads one way. A method call or an index on
  the result takes parentheses around the expression.

An arm that needs statements is a `do` expression, as a `switch` arm is:

```nupp
local provider = if target.host == "native" then do
    log("native")
    yield loading.image("osuuid")
end else loading.image("browser") end
```

### Statement or expression

A statement is never a bare expression, so position decides. An `if` that is
the first token of a statement opens the statement, whose arms are blocks.
Any other `if` opens the expression, whose arms are expressions. `do` and
`function` follow the same rule.

### The ternary

`c ? a : b` does not exist. The new compiler refuses it and names the
replacement:

```text
3:19: the ternary `c ? a : b` does not exist in Nupp: write `if c then a else b end`
```

`?` then marks only a value that may be `nil`: the type `T?`, `?.`, `??`
and `??=`. A `:` inside an expression is a method call. The rule that a
ternary's middle arm takes no method call has nothing left to guard.

`c and a or b` keeps the meaning the
[Lua compatibility](lua-compatibility.md#conditions-and-operators) spec
gives it. Where that spec refuses it, the fix is the `if` expression.

### Kept code

`docs/grammar.abnf` and the parser under `src/nupp/compiler` describe the
old compiler, which still reads the ternary. About 71 lines outside the old
compiler use one by text match: 20 in `src`, 34 in `tests` and 15 in
`bench`. Each converts by rule. `c ? a : b` becomes
`if c then a else b end`, a ternary nested in the last arm becomes an
`elseif`, and parentheses that only the ternary needed go:

```nupp
return self.value == other.value ? 0 : (self.value < other.value ? -1 : 1)
return if self.value == other.value then 0 elseif self.value < other.value then -1 else 1 end
```

The sites convert when kept code moves to the new compiler. The ternary
leaves `docs/grammar.abnf` in the same change.

### Proposed, not decided

These two rules are proposals. No task below builds them.

- **A line break ends a statement** unless a `(`, `[` or `{` is open, a
  header from `if`, `elseif`, `while`, `for` or `switch` to its `then` or
  `do` is open, the line ends with a binary operator, a comma, `=` or a word
  that needs an operand, or the next line starts with a binary operator,
  `=`, `.` or `:`. Under it an `if` expression is open from `if` to its
  `end`, so it wraps as a bracket does.
- **A type in a cast or test keeps its marks attached.** After `as` or `is`,
  a `*`, `?`, `<` or `[` belongs to the type only when it touches the type,
  and a union or intersection takes parentheses, as in `x as (A | B)`. Then
  `x as integer * 2` multiplies.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_if_expressions["if-expressions If expressions in the new compiler"]
    if_expressions_value["if-expressions-value Give a value from an if (R1, R2, R3)"]
    if_expressions_ternary["if-expressions-ternary Refuse the ternary (R4)"]
    if_expressions_operand["if-expressions-operand Take an if as any operand (R1)"]
  end
  subgraph phase_if_expressions_kept["if-expressions-kept Convert kept code"]
    if_expressions_convert["if-expressions-convert Rewrite the ternary sites"]
  end
  if_expressions_value --> if_expressions_ternary
  if_expressions_ternary --> if_expressions_operand
  if_expressions_operand --> if_expressions_convert
```
<!-- /task-graph -->

## Tasks

- [ ] `if-expressions` If expressions in the new compiler (**PHASE**)
  - [x] `if-expressions-value` Give a value from an `if` (R1, R2, R3)
    - Door: one-way: adds an expression form that source outside this repository can hold.
    - `src/compiler/edit` compiles an `if` expression with and without
      `elseif` arms, in in-process tests that run the result.
    - An `if` expression with no `else` is refused with the message that
      says to write `else nil`.
    - A statement `if` compiles as before.
  - [x] `if-expressions-ternary` Refuse the ternary (R4)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - `c ? a : b` is refused by `src/compiler/edit` with the message the
      design gives, in an in-process test.
    - A check over `src/compiler/edit` finds no ternary in its own source.
  - [ ] `if-expressions-operand` Take an `if` as any operand (R1)
    - An `if` expression compiles inside a larger expression, as a call
      argument and as a compound assignment's value, with operands
      evaluated left to right.
    - An arm written as a `do` expression compiles and gives the value it
      yields.
- [ ] `if-expressions-kept` Convert kept code (**PHASE**)
  - [ ] `if-expressions-convert` Rewrite the ternary sites
    - No `.nupp` source outside `src/nupp/compiler` holds a ternary.
    - `docs/grammar.abnf` has no `condexp` rule and no note on it.
