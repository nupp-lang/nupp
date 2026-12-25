---
order: 660
---

# Grammar

The grammar describes the syntax of Nupp source files. Each rule names
a construct and the tokens that form it.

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
