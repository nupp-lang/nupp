---
category: Language
---

# Error handling

A function that can fail in a way its caller should handle returns a typed
error as its last result. A broken invariant panics, unwinds to the nearest
task or worker boundary, and arrives there as a `Panic` value. Nothing else
catches it, so `pcall` and `xpcall` retire.

```nupp
export record ConfigError is Error
    path: string
end

local function loadconfig(path: string): Config, ConfigError?
    local text = files.read(path) or return ConfigError(path = path)
    return parse(text)
end

local config, err = loadconfig("app.toml")
if err then
    if err:find(files.NotFound) then
        config = defaults()
    else
        return nil, err
    end
end
```

## Requirements

- R1. `Error` is a root interface. A record satisfies it by writing
  `is Error`, and inherits its `error` constant, its `cause` field and its
  default `message`, `__tostring`, `chain` and `find` methods without
  declaring any of them.
- R2. `types.nameof(self)` as a field default is the name of the declaration
  that takes the field, a constant of each implementor where `is` inherits
  the field.
- R3. A result list whose last type is `E?`, where `E` satisfies `Error`,
  is correlated: `T, E?` means `(T, nil) | (nil, E)`. A pack union states
  any other shape, such as a count returned beside an error.
- R4. Testing any result slot whose type differs between the arms of a
  correlated union selects the arm and narrows the other results, the error
  slot included. Testing the first result keeps working.
- R5. A call whose results can hold an `Error` cannot drop it. A binding
  list that leaves the error slot unbound, or a call written as a
  statement, is refused unless the slot is bound to `_` or the call is
  passed to `assert`.
- R6. `assert` removes every arm whose error slot holds an `Error`, and
  panics with that error as the panic's cause.
- R7. When the error slot decides, `or return`, `or break` and `or continue`
  bind every success value, `or return` may construct an `Error` record
  whose `cause` is the forwarded error, and `or break` and `or continue`
  are refused. The protected call operand forms are deleted.
- R8. `Panic` is an `Error` carrying a kind, a message and a traceback. A
  panic runs the cleanups of the scopes it leaves and stops at the nearest
  task or worker boundary, which returns it as an ordinary trailing error.
- R9. `pcall` and `xpcall` are deleted once nothing in the repository calls
  them.
- R10. Every export that reports an expected failure returns a typed error,
  and an exported function that turns a callee's error into a panic is
  reported by a lint.
- R11. `@raises` describes when a function panics and names no type. The
  `raises` effect keeps its meaning, "may panic".
- R12. `errors.settle` turns a correlated result into one value, `T | E`,
  for a field, a collection or a task result.

## Design

### Two kinds of failure

An expected failure is one a correct program has to handle: a missing file,
malformed input, a refused connection. It is a value the function returns,
and its type is part of the signature.

A panic is a bug: a failed `assert`, an index out of bounds, an integer
overflow, a failed checked conversion or admission, or a direct `error`
call. No handler can repair one, and a panic that any call could catch
would make every call a possible catch site and leave whatever the panic
interrupted half-updated. A panic therefore travels only to a task or
worker boundary, where the code that was running is finished with.

`time.sleep` shows the split. Today it documents "@raises string when the
interval is invalid or cannot be scheduled". An invalid interval is the
caller's bug and stays a panic. Failing to schedule is an expected failure
and becomes a typed result.

### The `Error` interface

`Error` sits in the root vocabulary beside `Eq`, `ToString` and `Ordered`:

```nupp
export interface Error
    error: true = true
    typename: string = types.nameof(self)
    cause: Error?

    --- This error's own text, without its causes. Records override this.
    message: function(self): string

    --- The whole chain: `ConfigError: NotFound: app.toml`.
    __tostring: function(self): string

    --- This error, then each cause in turn.
    chain: function(self): ErrorChain

    --- The first error in the chain that is a `kind`, or nil.
    find: function<E is Error>(self, kind: Type<E>): E?
end

@default
function Error.message(self): string
    return self.typename
end

@default
function Error.__tostring(self): string
    if self.cause then
        return self:message() .. ": " .. tostring(self.cause)
    end
    return self:message()
end

@default
function Error.chain(self): ErrorChain
    return ErrorChain(next = self)
end
```

`find` walks the chain and compares each error's declaration with `kind`,
since a generic `E` has no test of its own at run time.

`is` already inherits an interface's members and its default bodies, so an
error needs no members of its own:

```nupp
export record Timeout is Error
end

export record NotFound is Error
    path: string
end

@override
function NotFound.message(self): string
    return "NotFound: " .. self.path
end
```

`ErrorChain` is a root record whose `__iter` is itself and whose `__next`
yields the error it holds and moves to that error's `cause`, so `for current in err:chain() do` visits
the outermost error first and stops after the innermost.

`message` is the one method a record overrides. `__tostring` prints the
chain from it, so a record that customizes its text cannot forget its
causes. `find` covers both matching an error's type and reaching a wrapped
one: `err:find(NotFound) ~= nil` asks whether the chain holds a `NotFound`.
Errors compare by identity, carry no traceback, and have no shared `kind`
member; a record with kinds declares its own literal union.

Interfaces are structural, so without the `error` constant every record
with a `__tostring` would satisfy `Error` and be held to the dropped-error
check. The constant is a field with a literal type and a construction
default. An interface field may state a default, and a declaration that
names the interface with `is` inherits it with the field, so a record
satisfies `Error` either by writing `is Error` or by declaring
`error: true = true` itself, and never by accident. The field is also the
interface's tag, so `value is Error` tests it at run time.

### `types.nameof`

`types.reflect(T).name` gives a declaration's name at comptime, but a
default body has no way to name the record that inherited it: a default is
compiled once and every implementor refers to the same body.
`types.nameof(self)` as a field default does. The record is known where
`is` inherits the field, so each implementor's default is its own name as
a string constant, which the shared `message` body reads from `typename`.
It costs one field read and needs no reflection data in the image.
Elsewhere, `types.nameof(value)` is the name of the value's static nominal
type, and a value whose static type is an interface or `any` is refused.

### Correlated results

The trailing error is the convention most Nupp code already follows, with
the error typed and tied to the values before it:

```nupp
export function read(path: string): bytes, FsError?
```

means

```nupp
export function read(path: string): (bytes, nil) | (nil, FsError)
```

A function returns its success values alone, `return text`, and the
missing error slot is `nil` by the ordinary value-list rules. It reports
failure with `return nil, FsError(...)`. A result list with several values
correlates the same way: `string, integer, ParseError?` is
`(string, integer, nil) | (nil, nil, ParseError)`.

An API whose values and error can both be present writes the pack union,
which is also more precise than the shorthand:

```nupp
function read(self, into: Span<u8>): (integer, nil) | (integer, IoError)
```

The shorthand applies only when the last result's type is an optional
`Error`. `T?, string?` keeps its current meaning, two independent results,
so code that has not moved is unaffected.

Results are values in registers or frame slots, exactly as they are now.
The union is a checker fact with no tag at run time: the error slot is the
discriminant.

### Narrowing

Correlated alternatives already narrow siblings when the first result is
tested for truthiness or a literal. The checker now selects an arm by any
slot whose type differs between the arms:

```nupp
local entry, err = db:lookup(key)     -- (Entry?, nil) | (nil, DbError)
if err then
    return nil, err
end
-- entry is Entry? here: a missing entry is a success, not a failure
```

Testing `err` is the idiom, because it works for every success type,
including `boolean` and optionals, where a test of the value cannot tell a
legitimate `nil` or `false` from a failure. `if not entry then` still
narrows where the success type is always truthy, so existing code keeps
checking. Assigning to a correlated binding breaks its link, as it does
today.

### Dropped errors

A call whose results include an `Error` slot must deliver that slot
somewhere:

```nupp
local text = files.read(path)           -- refused: the error is dropped
files.write(path, text)                 -- refused when write returns an error
local text, _ = files.read(path)        -- accepted: dropped on purpose
local text = assert(files.read(path))   -- accepted: a failure panics
```

The check is a type error, not a lint, and its diagnostic has fixes that
bind the error, wrap the call in `assert` or append `or return`. It applies
only to `Error` slots, so results typed `string?` are untouched.

### `assert`

`assert` stays a builtin the checker types directly. Today it narrows the
first result by truthiness, arm by arm, across a correlated union. It now
also removes each arm whose error slot holds an `Error`, and on that arm it
panics with a `Panic` whose kind is `"assert"` and whose `cause` is the
error, so the original error survives in the report:

```nupp
local config = assert(loadconfig(path))   -- Config
```

```text
panic: assert: ConfigError: NotFound: app.toml
```

An optional message is prepended as context. `assert(condition, message)`
is unchanged.

### Exit suffixes

[Exit suffixes](../../../docs/learn/language/exit-suffixes.md) decide on
the first result today and refuse correlated unions. When an operand's
results hold an `Error` slot, the error slot decides instead:

```nupp
local entry = db:lookup(key) or return          -- leaves only on DbError
local name, size = stat(path) or return         -- binds both success values
local file = (files.open(path) or return):readall() or return
```

The expression's value is the whole success arm without its error slot, so
a binding list takes every success value, and the `exit-suffix-binding`
lint does not apply to these operands. The forwarded pack is checked
against the enclosing results exactly as a written `return` is
(`NUPP2002`), so forwarding a `NotFound` from a function declared to
return `ConfigError` is refused and the place to wrap it is explicit.

`or return` may take one operand, the construction of an `Error` record,
which wraps the forwarded error:

```nupp
local text = files.read(path) or return ConfigError(path = path)
```

The checker fills in `cause` with the forwarded error and returns
`nil, ConfigError(path = path, cause = err)`. The construction may not set
`cause` itself, and no other operand is admitted: a bare name would read as
returning the record's constructor value, and an arbitrary expression would
hide the forwarded error. The suffix still lowers to a branch and the exit,
with one allocation on the failure path only.

`or break` and `or continue` have no caller to deliver an error to, so they
are refused on an operand with an `Error` slot. Skipping a failed item is
written out, where the drop is visible. On plain optionals and booleans,
where nothing is dropped, they keep working:

```nupp
local entry = index[key] or continue
local job = queue:pop() or break
```

The `pcall` and `xpcall` operand forms are deleted with those functions.

### Panics and boundaries

`Panic` is a root record:

```nupp
export type PanicKind = "assert" | "bounds" | "overflow" | "conversion" | "admission" | "error" | "cancelled"

export record Panic is Error
    kind: PanicKind
    text: string
    traceback: string
end

@override
function Panic.message(self): string
    if self.text == "" then
        return "panic: " .. self.kind
    end

    return "panic: " .. self.kind .. ": " .. self.text
end
```

`error(value)` panics with kind `"error"`. When `value` is an `Error` it is
the panic's `cause` and the text is empty, so the chain prints it once.
Otherwise the text is `tostring(value)`. A panic unwinds to the nearest
boundary, running the cleanups of each scope it leaves, as
[the language core](../../design/planning/rewrite-core/language-core.md#errors)
says. The boundaries are the places that already settle a coroutine or a
worker:

| Boundary | Returns |
| --- | --- |
| `Task:await()` | The task's results, `T..., Panic?` |
| `coroutine.run(body)` | The body's results, `T..., Panic?` |
| `coroutine.gather(bodies)` | Values and errors, with each failed branch's `Panic` in `errors` |
| `coroutine.race(bodies)` | The first settled value and its index, or the first branch's `Panic` |
| A worker task's `await` | The task's results, `T..., Panic?` |
| A program entry | Prints the panic and exits nonzero |

A scope stays fail-fast. A child's panic cancels its siblings, and a scope
left without anyone awaiting the failed child panics in turn, with the
child's panic as its cause. Cancellation keeps its own identity as kind
`"cancelled"`, so a boundary can tell a cancelled task from a failed one.

The test runner runs each test as a task, so a panic fails that test and
the suite continues. `assert.raises(body)` runs `body` under the same
boundary and checks that it panicked.

Running untrusted code is a worker boundary: its own heap, only `Send`
values crossing, and only the authority handed in. Fuel and memory limits
and preemption for that case belong to the plugin work, not to this spec.

### Retiring `pcall` and `xpcall`

`src/` mentions `pcall` about 650 times. Each call converts to one of three
things:

- a protected call around an expected failure becomes a typed result from
  the callee;
- a protected call that contains a failure, such as a request handler,
  becomes a task boundary;
- a test that checks for a raise uses `assert.raises`.

The library inventory marks both functions `Retire`. They are deleted once
nothing in the repository calls them, and the pack documentation's protected
call section and the exit suffix operand forms go with them.

### `@raises` and the `raises` effect

`@raises <Type> [text]` names a type nothing can catch by. It becomes
`@raises [text]`, a description of when the function panics, and
`NUPP1010`'s type resolution goes with the type. The `undocumented-raise`
lint keeps asking a documented function that calls `error` directly to say
so.

The `raises` effect is unchanged. It means a call may panic, and `@noraise`
regions use it to prove a region cannot.

### Library errors

The library moves to typed errors one domain at a time. `errors.Text` is a
stock error holding a string:

```nupp
export record Text is Error
    text: string
end

@override
function Text.message(self): string
    return self.text
end
```

It turns a `return nil, "message"` site into
`return nil, errors.Text(text = "message")` mechanically, so every export
can move to a typed result before its domain has error records of its own.
Each domain then replaces `errors.Text` with records callers can match,
such as `files.NotFound`.

The `escalated-error` lint reports an exported function that turns a
callee's `Error` into a panic, through `assert` or `error`, because an
export that does so takes the decision away from its caller. A program
entry and a test may do it freely.

### Values when one is needed

A correlated result is not a value, so it cannot be stored in a field, an
`Array` or a task's result as one. `errors.settle` converts it:

```nupp
local outcome = errors.settle(os.appdir("config"))   -- AppPath | FsError
outcomes[#outcomes] = outcome
```

Going back needs no helper:

```nupp
if outcome is FsError then
    return nil, outcome
end
return outcome
```

`settle` binds `T` and `E` from the columns of a correlated pack, which
generic inference does not do, so it is a builtin the checker types, as
`assert` is.

### Order and the stage-zero rule

The checker learns the new rules first. `src/` may use them only once a
seed that understands them is published and pinned, so the library port
follows a seed release, and `pcall` is deleted after the port. The
checker and panic phases are built in the current compiler and do not wait
on [core-interpreter](../compiler/core-interpreter.md#tasks).

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_errors_checker["errors-checker Teach the checker typed errors"]
    errors_interface["errors-interface Declare Error and its defaults (R1, R2)"]
    errors_correlated["errors-correlated Correlate a trailing error result (R3, R4)"]
    errors_dropped["errors-dropped Refuse a dropped error (R5)"]
    errors_assert["errors-assert Remove error arms in assert (R6)"]
    errors_suffixes["errors-suffixes Decide exit suffixes on the error slot (R7)"]
    errors_library_helpers["errors-library-helpers Add errors.Text and errors.settle (R10, R12)"]
  end
  subgraph phase_errors_panics["errors-panics Return panics from task and worker boundaries"]
    errors_panic_record["errors-panic-record Panic with a Panic record (R8)"]
    errors_boundaries["errors-boundaries Deliver panics as trailing errors (R8)"]
    errors_test_runner["errors-test-runner Contain a test's panic in its task"]
  end
  subgraph phase_errors_seed["errors-seed Make a seed that knows typed errors"]
    errors_seed_release["errors-seed-release Publish a seed with typed errors"]
    errors_pin_move["errors-pin-move Pin the typed-error seed"]
  end
  subgraph phase_errors_port["errors-port Move the library to typed errors"]
    errors_port_exports["errors-port-exports Return typed errors from every export (R10)"]
    errors_port_protected["errors-port-protected Replace every protected call in the repository (R9)"]
    errors_escalation_lint["errors-escalation-lint Report exports that turn errors into panics (R10)"]
    errors_raises_text["errors-raises-text Describe panics without a type (R11)"]
  end
  subgraph phase_errors_retire["errors-retire Delete pcall and xpcall"]
    errors_protected_removed["errors-protected-removed Delete the protected call functions (R9)"]
  end
  errors_interface --> errors_correlated
  errors_correlated --> errors_dropped
  errors_dropped --> errors_assert
  errors_assert --> errors_suffixes
  errors_suffixes --> errors_library_helpers
  errors_library_helpers --> errors_panic_record
  errors_panic_record --> errors_boundaries
  errors_boundaries --> errors_test_runner
  errors_test_runner --> errors_seed_release
  errors_seed_release --> errors_pin_move
  errors_pin_move --> errors_port_exports
  errors_port_exports --> errors_port_protected
  errors_port_protected --> errors_escalation_lint
  errors_escalation_lint --> errors_raises_text
  errors_raises_text --> errors_protected_removed
```
<!-- /task-graph -->

## Tasks

- [ ] `errors-checker` Teach the checker typed errors (**PHASE**)
  - [ ] `errors-interface` Declare `Error` and its defaults (R1, R2)
    - Door: one-way: `Error`, `types.nameof` and the default method names become public names every error record inherits.
    - `Error` is a root name, and `record E is Error end` satisfies it,
      prints its name through `tostring`, and walks `chain` and `find`
      through a two-level cause chain, in in-process tests.
    - A record with a `__tostring` and no `is Error` does not satisfy
      `Error`, and one that declares `error = true` does.
    - `types.nameof(self)` as a field default checks to the inheriting
      record's name as a constant, and on an interface or `any` value it
      reports a diagnostic with an `explain` entry.
    - The reference has an `Error` section the checker's diagnostics
      point at.
  - [x] `errors-correlated` Correlate a trailing error result (R3, R4)
    - Door: one-way: `T, E?` with an `Error` type gains a meaning signatures outside this repository rely on.
    - A signature ending in an optional `Error` type checks as the pack
      union the design gives, for one and for several success values,
      and `T?, string?` checks as before.
    - Testing the error slot narrows every sibling, for `boolean`,
      optional and record success types, and testing a truthy first
      result still does.
    - The packs reference section documents the shorthand and slot
      selection.
  - [x] `errors-dropped` Refuse a dropped error (R5)
    - A binding list without the error slot and a statement call are
      refused with a diagnostic whose fixes bind the slot, wrap the call
      in `assert` and append `or return`, and `_` and `assert` are
      accepted, in in-process tests.
    - A call returning `string?` in that position is not reported.
  - [ ] `errors-assert` Remove error arms in `assert` (R6)
    - `assert(f())` on a correlated result checks to the success values,
      and on the error arm panics with kind `"assert"` and the error as
      `cause`.
    - `assert(condition, message)` and truthiness narrowing behave as
      before, which the existing suites show.
  - [ ] `errors-suffixes` Decide exit suffixes on the error slot (R7)
    - Door: one-way: `or return Record(...)` is new syntax outside packages write.
    - `or return` on an operand with an `Error` slot binds every success
      value, forwards the error checked against the enclosing results,
      and with a record construction returns that record with `cause` set.
    - A construction that sets `cause`, an operand that is not an `Error`
      record construction, and `or break` or `or continue` on an `Error`
      operand are refused with diagnostics and `explain` entries.
    - The exit suffix reference describes the error slot rule and the
      wrapping operand.
  - [x] `errors-library-helpers` Add `errors.Text` and `errors.settle` (R10, R12)
    - Door: one-way: the `errors` module and its two names are public library surface.
    - `errors.settle(f())` checks to `T | E` and returns the value or the
      error, and `errors.Text` prints its text through `tostring`, in
      in-process tests.
- [ ] `errors-panics` Return panics from task and worker boundaries (**PHASE**)
  - [ ] `errors-panic-record` Panic with a `Panic` record (R8)
    - Door: one-way: `Panic` and its kinds become a public type every boundary returns.
    - Each panic source in the design produces its kind, text and a
      traceback naming the panicking line, and `error(err)` with an
      `Error` sets `cause`, in in-process tests.
    - Cleanups of every scope a panic leaves run once, in order.
  - [ ] `errors-boundaries` Deliver panics as trailing errors (R8)
    - Door: one-way: `await`, `coroutine.run`, `gather`, `race` and worker `await` change the shape of their results.
    - Each boundary in the design's table returns the panic as the
      design says, and a scope left with an unawaited failed child
      panics with that child's panic as `cause`.
    - Cancellation arrives as kind `"cancelled"`, distinct from a failure.
    - A program entry that panics prints the chain and exits nonzero.
    - The task scope and worker references describe the new results.
  - [ ] `errors-test-runner` Contain a test's panic in its task
    - A panicking test fails alone while the rest of its suite runs, and
      `assert.raises` checks a panic through the boundary without
      `pcall`.
- [ ] `errors-seed` Make a seed that knows typed errors (**PHASE**)
  - [ ] `errors-seed-release` Publish a seed with typed errors (**MANUAL**)
    - Door: one-way: a published release that later pins and outside builds fetch.
    - The release carries a core seed for every host in
      `STAGE0_CORE_HOSTS`, each built from a `main` that has every
      `errors-checker` and `errors-panics` task.
  - [ ] `errors-pin-move` Pin the typed-error seed
    - `scripts/toolchain.pins` names the new seed, and
      `nupp fixpoint --runtime core` passes from it.
- [ ] `errors-port` Move the library to typed errors (**PHASE**)
  - [ ] `errors-port-exports` Return typed errors from every export (R10)
    - Door: one-way: the result types of the library's fallible exports change for every caller.
    - No exported function in `src/` returns a `string?` error beside a
      value; each returns an `Error` type, `errors.Text` or a domain
      record.
    - `time.sleep` panics on an invalid interval and returns a typed
      error when it cannot schedule, and the other exports whose
      `@raises` mixed the two are split the same way.
  - [ ] `errors-port-protected` Replace every protected call in the repository (R9)
    - No `.nupp` source under `src/` or `tests/` calls `pcall` or
      `xpcall`, each site having become a typed result, a task boundary
      or `assert.raises`.
  - [ ] `errors-escalation-lint` Report exports that turn errors into panics (R10)
    - Door: one-way: `escalated-error` is a lint name projects configure.
    - The lint reports `assert` and `error` on a callee's `Error` in an
      exported function, not in a program entry or a test, with an
      `explain` entry, and `src/` passes it.
  - [ ] `errors-raises-text` Describe panics without a type (R11)
    - `@raises` takes only text, a type after it is reported with a fix
      that removes it, `NUPP1010` resolves no raise type, and
      every `@raises` in `src/` is rewritten.
- [ ] `errors-retire` Delete `pcall` and `xpcall` (**PHASE**)
  - [ ] `errors-protected-removed` Delete the protected call functions (R9)
    - Door: one-way: removes two public globals programs outside this repository call.
    - `pcall` and `xpcall` are gone from the prelude, the runtime and the
      IR. A call to either reports a diagnostic whose help names
      the replacements, and neither the pack nor the exit suffix
      reference describes them.
    - The library inventory has no row for either.
