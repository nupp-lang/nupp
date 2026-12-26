---
category: Language
---

# Local function declarations

A local function is written `local function name(`, not assigned to a local.
Searching for `function name(` then finds it, wherever it is.

```nupp
local function twice(n: integer): integer
    return n * 2
end
```

## Requirements

- R1. `local name = function(...)`, `const name = function(...)` and
  `export const name = function(...)` are refused where the declaration form
  means the same, with a fix that writes it.
- R2. The fix never changes what the program does.

## Design

The declaration form means the same as the binding when all of these hold:

- the statement binds one name to one `function` literal;
- the name has no written type;
- the body doesn't use that name for something declared outside.

| Today | Rewritten |
| --- | --- |
| `local f = function(...)` | `local function f(...)` |
| `const f = function(...)` | `const function f(...)` |
| `export const f = function(...)` | `export function f(...)` |

The others stay valid:

- **A written type.** `local close: @nosuspend function(): nil = function()`
  can state a type or an effect that the literal doesn't, and
  `local read: Read = function()` ties the function to a named type.
- **A body that uses an outer binding of the same name.** Inside
  `local assert = function(value) ... assert(value) ... end`, `assert` is
  the outer one. In `local function assert`, it would be the function
  itself. The rewrite would change what the program does.
- **Short functions**, `local twice = |x| -> x * 2`, which are values with no
  declaration form.
- **Functions assigned to a field or passed as an argument.**

A `local` that is assigned again later is still rewritten, because
`local function` binds a local that can be assigned.

`src` has 17 of these outside the exceptions, and `tests` has about 58.
`local function` already exists, so moving them needs no new seed.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_local_functions["local-functions Write local functions one way"]
    local_functions_refused["local-functions-refused Refuse a function bound to a local name (R1, R2)"]
  end
```
<!-- /task-graph -->

## Tasks

- [ ] `local-functions` Write local functions one way (**PHASE**)
  - [ ] `local-functions-refused` Refuse a function bound to a local name (R1, R2)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - Each row of the design's table is refused with a fix that writes the
      declaration, and each exception is accepted, in in-process tests.
    - No `.nupp` source in the repository has the refused form.
