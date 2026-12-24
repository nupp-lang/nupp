---
order: 660
---

# Grammar

Nupp's syntax is one ABNF grammar, embedded below straight from
`docs/grammar.abnf` rather than retyped. The parser is checked against that
file, so this page cannot drift from what actually parses.

```abnf
funcbody       = "(" [parlist] ")" block "end"
```

Notation is ABNF per RFC 5234 with RFC 7405 case sensitivity, so every quoted
terminal is case-sensitive: read `"if"` as `%s"if"`. Rule layering encodes
operator precedence and associativity, and the context-sensitive constructs
ABNF cannot express are marked `[CS-n]` and specified in the notes at the end.

Level 0 covers the untyped syntax. Level 1 adds annotations, generics,
`record`, `interface`, `struct` and `cdef` declarations, and types on
short-function parameters.

<<< @docs/grammar.abnf
