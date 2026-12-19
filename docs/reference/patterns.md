# String patterns

String patterns describe text to find, capture, or replace. Compile a pattern
with `string.pattern` when you want to reuse it or inspect its syntax tree.

```nupp
local date = string.pattern("%{year=%d%{4}}%-%{month=%d%{2}}")
local matched = date:exec("2026-12")
assert(matched and matched:get("month") == "12")
```

## Pattern syntax

Patterns use Lua classes, sets, captures, anchors, and repetitions. An
extension starts with `%{` and ends with a matching `}`.

| Pattern | Meaning |
| --- | --- |
| `%d%{4}` | Exactly four digits |
| `%d%{2,4}` | Two through four digits |
| `%d%{2,}` | At least two digits |
| `%{cat\|dog}` | `cat` or `dog`, in that order |
| `%{ab}+` | One or more occurrences of `ab` |
| `%{name=%a+}` | A text capture named `name` |

An entire decimal block is a count. A block beginning with an identifier and
an unescaped `=` is a named capture. Other blocks group their contents, and
unescaped top-level `|` separates their alternatives. Escape a literal `}`,
`|`, or `=` inside a block with `%`. Bracket sets and `%b` delimiters keep
their own syntax inside a block.

Names start with an ASCII letter or `_` and continue with ASCII letters,
digits, or `_`. Each name occurs once in a pattern. The matcher tries
alternatives in source order and can return to a later alternative when
the rest of the first choice fails.

`string.pattern(source, extended = false)` reads Lua pattern syntax. To
match a literal `{` in either mode, use `[{]`. After an extension block,
write `%-` for a literal hyphen.

## Captures

`string.find`, `string.match`, `string.gmatch`, and `string.gsub` accept a
string or a `string.Pattern`. Their method forms accept the same arguments.
Captures keep their positions in source order, including named captures.

```nupp
local result = string.pattern("%{%{left=a}|%{right=b}}()"):exec("b")
assert(result and result:get("left") == false and result:get(2) == "b")
assert(result:get(3) == 2 and result:get("other") == nil)
```

A capture that did not participate returns `false`. An empty text capture
returns `""`, and a position capture returns a byte offset. `nil` ends an
iterator or reports that a search found no match. Repetition reports the
last participating occurrence of each capture.

Replacement callbacks receive the capture tuple. A replacement table uses
the first capture as its key, and `%1` in replacement text expands an
absent first capture to empty text. `%0` expands the whole match.

## Source AST

`pattern.ast` is a deeply read-only source tree. Its version is `1`. Each
node gives a half-open range with 1-based byte offsets. The root records its
syntax and Unicode settings, whether it may match without consuming bytes,
and whether it is `regular` or `legacy`.

`pattern.ast.captures` contains numbered capture descriptors in source
order. Each descriptor records the optional name, whether the capture is a
text span or position, its source range, and whether it can be skipped or
repeated. `pattern:exec` returns a match whose `get` accepts a capture number
or name.

## UTF-8 mode

Patterns match bytes by default. Set `unicode = true` to match UTF-8
scalars. The subject and pattern text must be valid UTF-8, and a start
offset must fall at a scalar boundary. Match and capture offsets remain
byte offsets.

```nupp
local word = string.pattern("%a+", unicode = true)
local first, last = string.find("·café", word)
assert(first == 3 and last == 7)
```

In UTF-8 mode, `.` consumes one scalar. Set ranges, frontier assertions, and
balanced delimiters use scalars. Backreferences compare the original text.
The character classes use the Unicode 18.0.0 properties below, and an
uppercase class name complements its lowercase class. The packed property
tables occupy 19,080 bytes. [Unicode Character Database](https://www.unicode.org/reports/tr44/)

In paired macOS ARM64 standalone builds of `string.pattern("%a+")`, the byte
and Unicode modes each produced a 1,370,296-byte program bundle. Selecting
Unicode adds zero bytes to that bundle because both modes share the matcher
and its property tables.

| Class | Unicode property |
| --- | --- |
| `%a` | `Alphabetic` |
| `%c` | `Control` general category |
| `%d` | `Decimal_Number` general category |
| `%g` | Letters, marks, numbers, punctuation, and symbols |
| `%l` | `Lowercase` |
| `%p` | Punctuation general categories |
| `%s` | `White_Space` |
| `%u` | `Uppercase` |
| `%w` | `Alphabetic` or `Decimal_Number` |
| `%x` | `Hex_Digit` |
| `%z` | U+0000 |

## Resource limits

`regularOnly = true` refuses a pattern with `%b` balanced matching or a
backreference. Regular matching visits each reachable continuation at most
once per subject position. Both classes have work and scratch limits.

A caller can supply finite parser and matcher limits through
`string.PatternLimits`. Exhaustion raises a recoverable error. A `gmatch`
iterator keeps its work account for its lifetime, and `gsub` shares its work
account with matches called from replacement callbacks.
