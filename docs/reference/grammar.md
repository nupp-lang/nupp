---
order: 660
---

# Grammar

The grammar describes the syntax of Nupp source files. Each rule names a
construct and the characters that form it.

```abnf
call            = ["::" type-args] inline call-args
return-stmt     = %s"return" [spacing (expr-list [gap "," gap "..."] / "...")
                              / paren-expr *(gap "," gap expr)]
```

Write `decode::<Point>(bytes)` to supply a type argument at a call.
Leave it out when inference suffices, as in `decode(bytes)`.
The `::<` touches the callee, including in `reader:read::<u8>(4)`.
Declarations and types keep `function decode<T>(...)` and `Box<T>`.
Both `f(a<b,c>(d))` and `f(a < b, c > (d))` pass two comparisons.
Write `f(a::<b,c>(d))` to pass a single call.

Notation is ABNF per RFC 5234 with the case-sensitive strings of RFC 7405.
The rules are written over source characters, so nothing is implied
between two elements: `inline` and `spacing` stand for space on one line,
and `gap` and `separation` for space that may hold line breaks and
comments. A rule that says `inline` where it could say `gap` is one of the
places where a line break changes the reading.

A name is any word but a reserved one, and the rules at the end of the
grammar say so without a list of exceptions. A rule marked `OPEN` writes
down syntax that no spec has settled. The notes at the end list what ABNF
does not express.

`scripts/grammar/check.nupp` parses the grammar and runs the cases in
`scripts/grammar/cases.txt` through it: sources a rule must derive, sources
it must not, and sources it must derive in exactly one way.

```sh
scripts/seed-run scripts/script.nupp scripts/grammar/check.nupp
```

<<< @docs/grammar.abnf
