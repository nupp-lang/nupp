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

- R1. Explicit type arguments on a call start with `::<` touching the
  callee. Declarations and type applications still use `<...>`.
- R2. After `as` and `is`, a type's marks touch the type, and a union or an
  intersection takes parentheses. Types in declarations are unchanged.
- R3. The ABNF below defines where source may contain a gap, where it
  may contain only a gap without a line break, and where it must touch.
  A line break in a comment counts.
- R4. The `(` of call arguments or annotation arguments is on the line of
  the preceding callee, closing `>` or annotation name.
- R5. A returned value starts on the line of its `return`.
- R6. `@unsafe` in value position takes parentheses around the one
  expression it permits. Its block and function forms are unchanged.
- R7. `const...` does not exist.
- R8. An edit that changes only spacing or line breaks gives the tree and
  the diagnostics that a fresh parse of the edited text gives.
- R9. Nothing here is added to the old compiler under `src/nupp/compiler`.

## Design

### Source grammar

These ABNF productions describe the boundaries in this spec. They use
RFC 5234 core rules and RFC 7405 case-sensitive strings. There is no
implicit space. Adjacent symbols touch unless a production allows a gap.
`inline` allows a gap without a line break. `gap` allows any gap. Both can
be empty. `separation` requires whitespace or a comment.

Each production in angle brackets stands for a complete source form
without leading or trailing space or comments. Words match whole words,
so `returning` is a name. A long comment runs to its first matching
delimiter. A line comment cannot open with a long comment delimiter.
The line comment rule here includes its break because it separates two
forms. A final comment at the end of a file needs no break.

```abnf
inline        = *(horizontal / flat-comment)
gap           = *(horizontal / break / comment)
separation    = 1*(horizontal / break / comment)
horizontal    = SP / HTAB / %x0B / %x0C
break         = CRLF / LF CR / CR / LF
flat-comment  = <a complete long comment containing no CR or LF>
comment       = flat-comment / broken-comment / line-comment
broken-comment = <a complete long comment containing a CR or LF>
line-comment  = "--" *nonbreak break
nonbreak      = %x00-09 / %x0B-0C / %x0E-FF

call          = callee ["::" type-args] inline arguments
type-args     = "<" gap type-arg *(gap "," gap type-arg) gap ">"
arguments     = "(" gap [arg *(gap "," gap arg) gap] ")"
annotation    = "@" name [inline annotation-args]
annotation-args = "(" gap [attr *(gap "," gap attr) gap] ")"
return-stmt   = %s"return" [inline values]
values        = expr *(gap "," gap expr)
unsafe-value  = %s"@unsafe" inline "(" gap expr gap ")"

cast          = operand inline %s"as" gap target
test          = operand inline %s"is" gap target
target        = (type-base [type-args] / "(" gap type gap ")") *mark
mark          = "*" / "?" / "[" gap extent gap "]"
cast-product  = cast separation "*" gap factor

callee        = <a complete expression that accepts a call suffix>
name          = <an annotation name>
arg           = <one call argument>
attr          = <one annotation argument>
expr          = <one expression>
operand       = <the left operand at the precedence of as or is>
factor        = <the right operand of multiplication>
type-arg      = <one type argument>
type          = <a full type, including unions and intersections>
type-base     = <an unmarked type other than a union or intersection>
extent        = <an array extent>
```

The productions apply at the point where the enclosing grammar expects
that form. For example, `return-stmt` describes one statement, so
`return` followed by a line starting with `-1` cannot return that value.
The grammar makes no choice about how a compiler stores source positions.

### Type arguments on a call

```nupp
local p = decode::<Point>(bytes)
local n = reader:read::<u8>(4)
local a = f(a<b,c>(d))
local b = f(a::<b,c>(d))
```

The first two calls supply a type explicitly. The third passes two
comparisons, exactly as `f(a < b, c > (d))` does. The last passes one
call to `a` with type arguments `b` and `c`. Neither reading needs a
priority rule or knowledge of what the names mean.

The marker `::<` (turbofish) belongs only on a call with explicit type
arguments. Inference still uses `decode(bytes)`. A declaration still
writes `function decode<T>(...)`, and a type still writes `Box<T>`.
In `decode::<Box<T>> (bytes)`, each `>` closes one list. The opening
`(` shares a line with the final `>`.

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

These forms depend on where the line ends.

- **Arguments.** The `(` that opens call arguments or annotation arguments
  shares a line with the end of the callee, its type arguments or the
  annotation name. A bare `@inline` never takes arguments from the
  statement below it.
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
reads `@noraise`, `@requires` and `@ensures`. The generic span helper takes one
element type. The full grammar also covers methods, nested types and
multiple type arguments.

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

At cutover, insert `::` before the opening angle bracket of an explicit
call, using the old syntax tree. Include method calls and type arguments
stored on a qualified callee. Leave type applications, declarations,
comments, strings and inferred calls alone. Review a site with a gap
before the bracket, since the old parser could read two comparisons as
one call. Keep sources read by the pinned seed in its syntax until they
move.

A cast whose target the old parser reads as a union or an intersection,
such as `flags as T | MASK`, is parenthesized from that parser's tree
before anything is reformatted. A fix by text could change what working
code means.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_syntax_boundaries_lines["syntax-boundaries-lines Line breaks in the new compiler"]
    syntax_boundaries_facts["syntax-boundaries-facts Check source gaps against the ABNF (R3)"]
    syntax_boundaries_return["syntax-boundaries-return Start a returned value on its line (R5)"]
    syntax_boundaries_arguments["syntax-boundaries-arguments Keep an argument list on its name's line (R4)"]
    syntax_boundaries_removed["syntax-boundaries-removed Refuse const... (R7)"]
    syntax_boundaries_edits["syntax-boundaries-edits Hold edits to the fresh parse (R8)"]
  end
  subgraph phase_syntax_boundaries_types["syntax-boundaries-types Types inside expressions"]
    syntax_boundaries_generic_calls["syntax-boundaries-generic-calls Use turbofish for explicit calls (R1)"]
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

- [ ] `syntax-boundaries-lines` Line breaks in the new compiler (**PHASE**)
  - [x] `syntax-boundaries-facts` Check source gaps against the ABNF (R3)
    - In-process tests distinguish `f(x)`, `f (x)` and `f` followed by
      `(x)` on the next line. The first two are calls. The third cannot
      be one call. Repeat with a long comment in place of the space,
      with and without a line break inside it.
  - [x] `syntax-boundaries-return` Start a returned value on its line (R5)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - A `return` whose value starts on a later line is refused with a
      message that says to move the value up or open `(` on the line.
    - `return (` with its value on later lines compiles.
  - [x] `syntax-boundaries-arguments` Keep an argument list on its name's line (R4)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - A `(` that starts a line does not continue the call or the annotation
      above it.
  - [x] `syntax-boundaries-removed` Refuse `const...` (R7)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - `const...` is refused by `src/compiler/edit` with a message that says
      it does not exist, and a check finds none in its own source.
  - [x] `syntax-boundaries-edits` Hold edits to the fresh parse (R8)
    - Inserting a line break after `return` or before the `(` in `f(x)`
      gives the tree and diagnostics of a fresh parse of the edited text.
      Removing the break restores the original result.
- [ ] `syntax-boundaries-types` Types inside expressions (**PHASE**)
  - [ ] `syntax-boundaries-generic-calls` Use turbofish for explicit calls (R1)
    - Door: one-way: explicit calls change from `f<T>(x)` to `f::<T>(x)`.
    - `decode::<Point>(bytes)` and `reader:read::<u8>(4)` take type
      arguments. `decode<Point>(bytes)` is refused.
    - `f(a<b,c>(d))` passes two comparisons. `f(a::<b,c>(d))` passes one
      call. Each example has one derivation in the grammar.
    - Explicit and inferred calls with the same types share an instance.
  - [ ] `syntax-boundaries-casts` Attach a cast's type marks (R2)
    - Door: one-way: changes what `flags as T | MASK` means.
    - Each row of the design's table parses as its reading.
    - `x as T*2` is refused with both forms in the message.
  - [ ] `syntax-boundaries-unsafe` Parenthesize `@unsafe` values (R6)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - `@unsafe read(p)` in value position is refused with a fix that wraps
      the operand alone.
  - [ ] `syntax-boundaries-edits-types` Hold spacing edits to the fresh parse (R8)
    - Adding and removing `::` before the type arguments gives the tree
      and diagnostics of a fresh parse, including for comparison pairs.
- [ ] `syntax-boundaries-kept` Convert kept code (**PHASE**)
  - [ ] `syntax-boundaries-convert` Rewrite kept sites from the old tree
    - Explicit calls gain `::` from their syntax nodes. No declaration
      or type application changes.
    - Every cast or test whose target the old parser reads as a union or
      an intersection is parenthesized, from that parser's tree.
    - Every `@unsafe` on an expression wraps its operand alone.
    - A `return` whose value starts on a later line is reported before
      conversion.
