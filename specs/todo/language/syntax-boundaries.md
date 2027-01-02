---
category: Language
---

# Syntax boundaries

Two boundaries are visible when reading Nupp left to right: where a type
ends and an expression resumes, and which expression holds permission to
do something unsafe. Nupp keeps the Lua conventions people know and adds
the few rules that make those boundaries a matter of what is written, not
of what the parser can work out.

## Requirements

- R1. A call's type arguments open with a `<` that touches the callee. A
  `<` with space before it compares.
- R2. After `as` and `is`, a type's marks touch the type, and a union or an
  intersection takes parentheses. Types in declarations are unchanged.
- R3. The tokenizer records, for each token, whether it touches the token
  before it and whether a line break comes before it. The parser reads
  those facts only where an expression can end.
- R4. The `(` of call arguments or annotation arguments is on the line of
  the name before it.
- R5. A returned value starts on the line of its `return`.
- R6. `@unsafe` in value position takes parentheses around the one
  expression it permits. Its block and function forms are unchanged.
- R7. `const...` does not exist.
- R8. An edit that changes only spacing or line breaks gives the tree and
  the diagnostics that a fresh parse of the edited text gives.
- R9. Nothing here is added to the old compiler under `src/nupp/compiler`.

## Design

### Type arguments on a call

```nupp
local p = decode<Point>(bytes)     -- type arguments
local q = f(a < b, c > (d))        -- two comparisons, two arguments
```

A `<` that touches the callee starts type arguments only when the list
closes and call arguments follow it. Otherwise it compares, as every `<`
with space before it does. A plain `a<b` compares.

`f(a<b,c>(d))` fits both readings. The attached form takes the generic
one, and the diagnostic for a mismatch offers `f((a < b), c > (d))`.

Nested type arguments still close on `>>`, which the parser reads as two
closers.

### Types after `as` and `is`

The marks `*`, `?`, `[` and `<` belong to the type only when they touch
it. A union or an intersection is written in parentheses, and a
parenthesized type takes the whole type grammar.

| Source | Reading |
| --- | --- |
| `x as T*` | Cast to a pointer |
| `x as T * 2` | Multiply the cast's result |
| `x as T < limit` | Compare the cast's result |
| `x as Box<T>` | Cast to a generic type |
| `flags as T \| MASK` | Bitwise or of two values |
| `flags as (A \| B)` | Cast to a union |
| `x as T[i]` | Cast to an array type |
| `(x as T)[i]` | Index a value |

`x as T*2` is refused, and the diagnostic shows both `x as T * 2` and
`(x as T*)`.

### Line breaks

The tokenizer records two facts for each token: it touches the token
before it, and a line break comes before it. A break inside a comment
counts. The parser reads them in these places only:

- **Arguments.** The `(` that opens call arguments or annotation arguments
  is on the line of the name before it. A `(` that starts a line starts a
  statement, so a bare `@inline` never takes arguments from the statement
  below it.
- **Return.** A returned value starts on the line of `return`. A `return`
  that ends its line returns nothing. `return (` may carry its value on
  the lines that follow.
- **`as` and `is`.** They are operators on the line of their operand and
  names elsewhere, so a line that starts `is(T)` is a call.

A wrapped binary expression and a method chain continue across lines as
they do in Lua. A statement boundary inside a `do ... yield ... end` arm
holds wherever the enclosing `if` expression stands, a call's arguments
included.

The formatter keeps every break these rules read.

A rule decided by the next token alone is not used. It reads `return`
followed by a line starting `-1` as one statement, when the `return` was
meant to end.

### `@unsafe` in value position

```nupp
local n = @unsafe(read(p)) + check()
```

The parentheses hold the one expression the permission covers. The block
form `@unsafe do ... end` and the function form are unchanged. A site that
reads `@unsafe read(p) + check()` converts to the line above. Wrapping the
sum would widen the permission.

### Forms that stay

- Contextual names such as `type`, `record`, `new`, `as` and `is`.
- `~=` for inequality and `:` for a method call.
- The pipes of a short function, `|x| -> e`.
- The [`if` expression](if-expressions.md) with its required `else` and
  closing `end`.

`switch` is a reserved word, so the parser reads `switch e do` directly.

### What the new compiler reaches

`src/compiler/edit` parses returns and calls, and of the annotations it
reads `@noraise`, `@requires` and `@ensures`. It has no casts, no type arguments on a
call and no `@unsafe`. The first phase builds the facts and the rules its
grammar reaches. The second waits for the syntax it names.

### Kept code

Counts are syntax nodes from the old parser over 1,790 `.nupp` files
outside the old compiler, at `79181a4d7`.

| Observation | Count |
| --- | ---: |
| Calls with type arguments | 4,744 |
| Of those, with space before `<` | 0 |
| Return statements | 32,236 |
| Of those, with the value starting on a later line | 0 |
| `@unsafe` on an expression | 257 |
| `const...` nodes | 0 |

A cast whose target the old parser reads as a union or an intersection,
such as `flags as T | MASK`, is parenthesized from that parser's tree
before anything is reformatted. A fix by text could change what working
code means.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_syntax_boundaries_lines["syntax-boundaries-lines Line facts in the new compiler"]
    syntax_boundaries_facts["syntax-boundaries-facts Record adjacency and line breaks per token (R3)"]
    syntax_boundaries_return["syntax-boundaries-return Start a returned value on its line (R5)"]
    syntax_boundaries_arguments["syntax-boundaries-arguments Keep an argument list on its name's line (R4)"]
    syntax_boundaries_removed["syntax-boundaries-removed Refuse const... (R7)"]
    syntax_boundaries_edits["syntax-boundaries-edits Hold edits to the fresh parse (R8)"]
  end
  subgraph phase_syntax_boundaries_types["syntax-boundaries-types Types inside expressions"]
    syntax_boundaries_generic_calls["syntax-boundaries-generic-calls Attach a call's type arguments (R1)"]
    syntax_boundaries_casts["syntax-boundaries-casts Attach a cast's type marks (R2)"]
    syntax_boundaries_unsafe["syntax-boundaries-unsafe Parenthesize @unsafe values (R6)"]
    syntax_boundaries_edits_types["syntax-boundaries-edits-types Hold spacing edits to the fresh parse (R8)"]
  end
  subgraph phase_syntax_boundaries_kept["syntax-boundaries-kept Convert kept code"]
    syntax_boundaries_convert["syntax-boundaries-convert Rewrite kept sites from the old tree"]
  end
  syntax_boundaries_facts --> syntax_boundaries_return
  syntax_boundaries_return --> syntax_boundaries_arguments
  syntax_boundaries_arguments --> syntax_boundaries_removed
  syntax_boundaries_removed --> syntax_boundaries_edits
  syntax_boundaries_edits --> syntax_boundaries_generic_calls
  syntax_boundaries_generic_calls --> syntax_boundaries_casts
  syntax_boundaries_casts --> syntax_boundaries_unsafe
  syntax_boundaries_unsafe --> syntax_boundaries_edits_types
  syntax_boundaries_edits_types --> syntax_boundaries_convert
```
<!-- /task-graph -->

## Tasks

- [ ] `syntax-boundaries-lines` Line facts in the new compiler (**PHASE**)
  - [ ] `syntax-boundaries-facts` Record adjacency and line breaks per token (R3)
    - Each token of `src/compiler/edit` carries whether it touches the
      token before it and whether a line break precedes it, with a break
      inside a comment counted, in in-process tests.
  - [ ] `syntax-boundaries-return` Start a returned value on its line (R5)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - A `return` whose value starts on a later line is refused with a
      message that says to move the value up or open `(` on the line.
    - `return (` with its value on later lines compiles.
  - [ ] `syntax-boundaries-arguments` Keep an argument list on its name's line (R4)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - A `(` that starts a line does not continue the call or the annotation
      above it.
  - [ ] `syntax-boundaries-removed` Refuse `const...` (R7)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - `const...` is refused by `src/compiler/edit` with a message that says
      it does not exist, and a check finds none in its own source.
  - [ ] `syntax-boundaries-edits` Hold edits to the fresh parse (R8)
    - Inserting one newline after `return`, and one space before a `<`,
      gives the tree and the diagnostics of a fresh parse of the edited
      text.
- [ ] `syntax-boundaries-types` Types inside expressions (**PHASE**)
  - [ ] `syntax-boundaries-generic-calls` Attach a call's type arguments (R1)
    - Door: one-way: changes what `f(a < b, c > (d))` means.
    - `decode<Point>(bytes)` takes a type argument, and
      `f(a < b, c > (d))` passes two arguments.
    - A spaced `<` after a callee never starts type arguments.
  - [ ] `syntax-boundaries-casts` Attach a cast's type marks (R2)
    - Door: one-way: changes what `flags as T | MASK` means.
    - Each row of the design's table parses as its reading.
    - `x as T*2` is refused with both forms in the message.
  - [ ] `syntax-boundaries-unsafe` Parenthesize `@unsafe` values (R6)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - `@unsafe read(p)` in value position is refused with a fix that wraps
      the operand alone.
  - [ ] `syntax-boundaries-edits-types` Hold spacing edits to the fresh parse (R8)
    - Inserting one space before the `<` of a call's type arguments gives
      the tree and the diagnostics of a fresh parse.
- [ ] `syntax-boundaries-kept` Convert kept code (**PHASE**)
  - [ ] `syntax-boundaries-convert` Rewrite kept sites from the old tree
    - Every cast or test whose target the old parser reads as a union or
      an intersection is parenthesized, from that parser's tree.
    - Every `@unsafe` on an expression wraps its operand alone.
    - A `return` whose value starts on a later line is reported before
      conversion.
