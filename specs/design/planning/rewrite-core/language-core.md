---
repo: nupp
category: Language
---

# Language core

The language core is the set of semantics the rewritten compiler core
implements: values, types, dispatch, errors, effects and compile-time
evaluation. Typed IR, execution, placement and reclamation are
written against this contract and cite its sections.

## Design

Status: adopted design for the
[core rewrite](../../../todo/planning/rewrite-core.md#phases). The
[editions spec](../../../todo/language/editions-and-migration.md) brings the
current compiler and every package onto these semantics; the core
interpreter spec of phase 3 (`specs/todo/compiler/core-interpreter.md`) is its
first complete implementation.

Date: 2026-12-23

Related: [portable IR](typed-bytecode.md#design),
[handlers and staging](handlers-and-staging.md#design),
[storage and reclamation](placement-and-collector.md#design),
[incremental compiler](incremental-compiler.md#design).

### Scope

This contract sets the language rules the
[language contract](../../../todo/language/nupp-language-contract.md#requirements)
follows. It folds in
[byte types](../../runtime/nupp-native-runtime/byte-types.md#design), gives
structs value semantics, and absorbs the method protocol of the
[`retire-metatables`](../../../todo/language/retire-metatables.md#design) spec.

Nupp defines these semantics on its own terms. A difference from Lua is
never a bug, and `.lua` input is removed with the old edition.

### Numbers

The numeric types are fixed width, and every one is a value type with
arithmetic:

| Type | Values |
| --- | --- |
| `i8`, `i16`, `i32`, `i64` | Two's complement signed integers |
| `u8`, `u16`, `u32`, `u64` | Unsigned integers |
| `f32`, `f64` | IEEE 754 binary floats |
| `boolean` | `true` and `false`, never a number |

`number` and `integer` are removed. No width is storage-only: `i8` and
`u16` are ordinary locals, parameters and results, and arithmetic on them
stays in their width. No integer is boxed.

```nupp
local count: i32 = 3
local scale: f32 = 0.5
local total = count * 4          -- i32
local half = f32(count) * scale
```

#### Untyped constants

A numeric literal, and an expression built only from literals and named
constants, is an untyped constant. It is exact, takes the type its context
expects, and defaults to `i64` for an integer constant and `f64` for one
with a fraction or exponent when the context expects none. A constant that does
not fit the type it meets is a compile error, not a wrap:

```nupp
local small: u8 = 255
const MASK = 1 << 40             -- exact until used
local wide = MASK                -- i64
local ratio = 1 / 3.0            -- f64
```

```nupp:refused
local tooBig: u8 = 256        -- the constant does not fit u8
```

The `LL` and `ULL` suffixes are removed: the expected type, or an explicit
conversion, states the width.

#### Arithmetic and conversion

Arithmetic takes two operands of one type and produces that type. Mixing
widths, signedness or integer with float is a compile error that names the
conversion. Conversions are explicit calls, and each width offers three forms:

- checked, which traps when the value does not fit;
- wrapping, which keeps the low bits;
- saturating, which clamps to the type's range.

`i32(x)` is the checked form, `math.i32.wrap(x)` the wrapping one and
`math.i32.saturate(x)` the saturating one, and every other width has the same
three.

A float to integer conversion truncates toward zero and traps on NaN or an
out-of-range value in its checked form.

Integer `+`, `-`, `*` and unary `-` trap on overflow. The explicit wrapping and
saturating operations are the way to ask for modular or clamped arithmetic.

`^` is defined on floats only, and `math.<width>.pow` raises an integer.
`>>` is a logical shift and `~>>` an arithmetic one. A count at or past the
width gives 0 for `<<` and `>>`, and for `~>>` the sign fill: 0, or -1 for a
negative value. A negative count traps. `math.floor` and `math.ceil` return
`i64` and trap when the result does not fit.

Integer division by zero traps.

`type(value)` gives the value's type as a value that compares with `==` and
works as a map key, so `type(x) == User` asks what `x` holds. It is not a
string: comparing it with one is a compile error that points to the `is`
test, which also narrows. `math.type` does not exist.

#### Floats

Floats follow IEEE 754 exactly: no fused multiply-add contraction, no
reassociation and no flush to zero unless code asks for it. A loop may opt into
reassociation for reductions with an annotation, which the vectorizer reads.
`==` on floats is IEEE equality, so NaN is unequal to itself, and a NaN key is
refused by a hashed collection at insertion.

### Indexing

Every index is 0-based: `Array<T>`, `Span<T>`, `T[N]`, `Columns<T>`, string
byte offsets and every library function that takes or returns a position.
`#value` is a length and never a last index.

```nupp
local scores: Array<i32> = {10, 20, 30}
assert(scores[0] == 10)
assert(scores[#scores - 1] == 30)

for index, score in scores do
    print(index, score)          -- 0 10, 1 20, 2 30
end
```

A library function that takes or returns a position keeps its name and counts
from 0: `string.sub`, `table.insert`, `table.remove`, `table.move` and
`table.unpack` among them.

Indexing out of bounds traps unless a refinement proves the index in range, in
which case the check is not emitted. See
[predicate refinements](#predicate-refinements).

### Nil and optionals

A type does not include `nil`. `T?` is `T` or `nil`, and narrowing a `T?` to
`T` follows the existing flow rules. A record reference, interface value,
string or collection held as `T?` uses a spare bit pattern for `nil`, so
optionality costs no extra word where the layout has one.

### Conditions, loops and calls

A condition is a `boolean` or an optional value. Nothing else has a truth
value, so `if count then` is refused when `count` is an `i64`. An optional
passes when it isn't `nil`, and a `boolean?` passes only when it is `true`.
`and` and `or` return one of their operands. `c and a or b` is a compile
error when `a` is a boolean or an optional, since it could give `b` for a
true `c`. The message says to write an `if`.

The variable of a numeric `for` is read only in its body. `goto` and labels
do not exist. Neither do user globals: `_G`, `_ENV`, `setfenv` and `getfenv`
are gone, and `global` stays reserved for the prelude.

A parameter list may end in a named pack, `...args: T`. `args` is a read-only
local. `#args` and `args.n` both give the count, nils included, `args[i]`
reads one from 0, and `args...` passes them on. A bare `...` can only be
passed on. `select` and `table.pack` do not exist.

A call in return position is an ordinary call. `@tail return f(x)` asks for a
jump, and is a compile error where one is impossible.

### Strings and bytes

A `string` is an immutable sequence of bytes that is always valid UTF-8. Every
constructor validates: a literal whose escapes produce invalid UTF-8 is a
compile error, and building a string from `bytes` returns a result that fails
on invalid input. `#s` is the byte length in constant time, and positions are
byte offsets from 0. Slicing at an offset that is not a code point boundary
traps.

```nupp
local name = "café"
assert(#name == 5)
for offset, point in name:codes() do
    print(offset, point)         -- byte offset, code point
end
```

`..` joins strings, and accepts an integer or a float through `tostring`. Any
other operand is refused. `string.len(s)` is `#s`. `string.char` takes bytes
from 0 to 127: a constant above that is a compile error that points to
`utf8.char` or `bytes`, and a computed one traps. `string.pack`,
`string.unpack` and `string.packsize` do not exist, and `bytes` covers binary
layouts.

`bytes` holds arbitrary binary data, and `Span<u8>` views either one.
Binary data never travels as a `string`. Validation is a vector routine on
every target that has one.

The string library has no pattern syntax. Plain-text search, splitting,
trimming and replacement are string helpers, and patterns are the `regex`
module, as
[text matching](../../../todo/standard-library/nupp-text-patterns.md#requirements)
says. Every offset either takes or returns is a byte offset from 0.

### Records, structs and interfaces

Records and structs are nominal; interfaces are structural.

| Declaration | Identity | Assignment and ordinary arguments |
| --- | --- | --- |
| `record` | One identity per instance | Share the instance |
| `struct` | A value | Copy the fields by their semantics |
| `interface` | The contained value's semantics | Preserve the concrete type's copy rule |

A struct can hold strings, arrays, optionals, functions, generic values,
other structs and record references. An inline layout cannot contain itself
by value. Copying a field of reference type shares the object. Binding an
element or a field to a fresh local copies its value. Writing a subfield in
place changes the original place. A writable `exclusive` parameter can
change the caller's value. A closure captures the binding, so all users of
a captured mutable local see writes to that local.

A large read-only argument can travel by address when the compiler proves
the copy unobservable. An interface box must preserve value copies and
record aliases. Both declarations support methods and interfaces. Only a
`cdef struct` promises C layout. The compiler may inline either declaration
when it preserves the observable semantics.

#### Weak fields and ownership rings

A field declared `weak` names an object without keeping it alive:

```nupp
record Entry
    newer: Entry?
    weak older: Entry?
end
```

Its type is an optional record or other shared reference. Reading it gives
the object, held for as long as the result is used, or nil once the last
owner has let go. A struct can have a weak field, and its copies are weak too.
`weak` is a word only in this position, so it stays usable as a name.

Objects can reference each other in a cycle, but separately owned objects
can't own each other in one, as they would never be freed. The compiler infers
which objects share an owner, so a tree with parent pointers or a doubly linked
list needs no annotation. The checker rejects a store only when it finds no
common owner that stays bounded. The error shows the cycle and offers a `weak`
field or a shared region. [Cycles](placement-and-collector.md#cycles) has the
rule.

#### Methods follow their declaration

A record, struct or interface declares its fields and associated types inside
its declaration, and every function that belongs to it outside, with the type
in its name: `function Vec.length(self)`. A function body inside a declaration
is refused. The function stands in the same file and scope as the type, and a
type from another module can't be given one, so there are no extension
methods. An interface's declaration lists the signature of every method it
has. It may give one a default implementation, written outside and marked
`@default`, which applies when the method is called through the interface
value or a bounded generic. A record never gains a method by satisfying an
interface. The [methods spec](../../../todo/language/methods.md) builds this.

```nupp
local record Vec
    x: f64
    y: f64
end

function Vec.length(self): f64
    return math.sqrt(self.x * self.x + self.y * self.y)
end
```

#### Interface satisfaction

A type satisfies an interface when it has every member the interface names,
with compatible signatures and effects, checked where the value meets the
interface. No `is` clause is needed, and an `is` clause is a checked claim.

An associated type is answered by the satisfying type. A record or struct may
bind it explicitly in its declaration. Otherwise the checker infers it from the
signatures of the methods that match the interface, and two different answers
are an error that asks for the explicit binding. An anonymous structural type
answers only by inference.

#### Generics

A generic function or type is specialized for each instantiation. A cold or
very large instantiation may share one body that takes its type arguments as a
dictionary of operations. Which one a build uses is the compiler's choice under
a size budget, never a semantic difference. Type parameters are invariant.

#### Inference stops at exports

Locals and private functions infer their types. An exported function, field,
constant or type states its full type, so a module's interface is known from
its syntax without checking a body.

### Method protocol

Operators and builtin behavior are methods with reserved names written in the
declaration. The checker binds each from the declaration at compile time, and
a call through a known type is a direct call.

| Method | Used by | Signature and rules |
| --- | --- | --- |
| `__eq` | `==`, `~=` | `(self, other: self): boolean`. `~=` is its negation |
| `__hash` | Keys of `Map` and `Set` | `(self): u64`. Defined together with `__eq` |
| `__cmp` | `<`, `<=`, `>`, `>=`, sorting | `(self, other: self): i32`, negative, zero or positive. Requires `__eq` |
| `__add`, `__sub`, `__mul`, `__div` | Arithmetic | `(self, other: R): O` |
| `__unm` | Unary `-` | `(self): O` |
| `__len` | `#` | `(self): i64` |
| `__index` | `x[k]` | `(self, key: K): V`. Real indexing, not a fallback lookup |
| `__newindex` | `x[k] = v` | `(self, key: K, value: V)` |
| `__indexmut` | `x[k]` written in place | `(self, key: K): V`, a writable borrow of `self`. [Write tracking](../../../todo/language/write-tracking.md) builds it |
| `__insert` | `table.insert` | `(self, key: K, value: V)`. Makes room at `key`, where `__newindex` replaces what is there |
| `__remove` | `table.remove` | `(self, key: K): V?`. The only way an entry leaves a collection |
| `__call` | `x(...)` | Any signature |
| `__iter` | `for a, b in x` | `(self): I`, where `I` has `__next` |
| `__next` | Each step of a loop | `(self): (A?, B?)`. The loop ends when the first result is `nil` |
| `__tostring` | `tostring`, `print`, formatting | `(self): string` |
| `__literal` | `{...}` where the type is expected | Static `(count: i64): self`, then `__push` for positional entries and `__newindex` for keyed ones |
| `__close` | End of the owning scope | `(takes self)`. The value is affine with `__close` as its cleanup |
| `__drop` | Release by the owner | `(takes self)`, exactly once |

An operator uses the left operand's method and never the right operand's, so
`2 * v` is an error that says to write `v * 2`. `%`, `^`, `//`, `&`, `|`, `~`,
`<<`, `>>` and `..` have no method: they always mean integers, floats or
strings. A set offers `union`, `intersection` and `difference` as named
methods. Each method is published as a structural
interface at the root, beside `Array` and `Map`, since these are the language's
own vocabulary: `Eq`, `Hash`, `Ord`, `Add<R, O>`, `Sub<R, O>`, `Mul<R, O>`, `Div<R, O>`, `Neg<O>`,
`Numeric`, `Len`, `Index<K, V>`, `IndexMut<K, V>`,
`Iterator<A, B>`, `Iterable<A, B>`, `ToString`, `FromLiteral<T>`,
`FromMapLiteral<K, V>`, `Close`, `Drop` and `Ordered`. A local declaration of
the same name shadows a root one.

```nupp
local struct Vec2
    x: f32
    y: f32
end

function Vec2.__add(self, other: Vec2): Vec2
    return Vec2(x = self.x + other.x, y = self.y + other.y)
end

local function sum<T is Add<T, T>>(items: Span<T>, zero: T): T
    local total = zero
    for _, item in items do
        total = total + item
    end
    return total
end
```

`__lt`, `__le`, `__gc`, `__mode`, `__pairs`, truthiness overloading and
`setmetatable` are removed. Metatables do not exist.

A function of type `(): (A?, B?)` is an iterator too: `for a, b in f` calls
it for each step and ends when the first result is `nil`. A loop takes no
state, control or closing value beside it.

`table.insert`, `table.remove` and `table.unpack` are free functions over
these methods. `table.move(source, first, last, target, destination?)` is a
plain function that copies a block between values that coerce to `Span<T>`.
It handles overlap, and any other type is a compile error. A type that wants
its own block copy offers a method for it.

### Equality and hashing

A record without `__eq` compares by identity and hashes by identity. A struct
compares and hashes field by field unless it defines `__eq` and `__hash` or
opts out. Numbers, booleans and strings satisfy `Eq`, `Hash` and `Ord` without
methods; floats order by IEEE comparison and refuse NaN as a key. Hashing and
iteration order never depend on addresses: every `Map` and `Set`
implementation iterates in an order fixed by its keys, its hash seed and the
operations applied to it, and the seed is state a snapshot captures. Which
order that is belongs to the implementation. `Ordered` promises one, as
[Collections](#collections) says.

### Collections

The collections are library types over the same layout features any user type
can use:

| Type | Meaning |
| --- | --- |
| `Array<T>` | Owning, growable, contiguous. Elements are stored by their layout: a struct or number inline, a record as a reference |
| `Span<T>` | A borrowed view, readonly or writable: a pointer and a length |
| `T[N]` | A fixed-size value stored inline, for struct fields, locals and C layouts |
| `Columns<T>` | Structure-of-arrays storage of a struct type, one column per field |
| `Map<K, V>` | An interface: lookup, insertion, removal and iteration by key |
| `Set<T>` | An interface: membership, insertion, removal and iteration |
| `HashMap<K, V>`, `HashSet<T>` | The default implementations, hashed by `Hash` and insertion ordered |
| `SortedMap<K, V>`, `SortedSet<T>` | Ordered by the key's `Ord` |

A keyed literal with no expected type, or with `Map<K, V>` or `Set<T>` as
its expected type, builds a `HashMap` or `HashSet`, and code that names
`Map<K, V>` as a type accepts any implementation. An implementation may
leave its order unspecified, such as a compact hash table that iterates in
bucket order. One that promises an order satisfies `Ordered` with an
`order()` method that gives `"insertion"` or `"sorted"`. Interfaces are
structural, so a marker with no members would be satisfied by every type; the
method makes the promise something a declaration states. Code that depends
on the order says so in its bound, such as `M is Map<K, V> & Ordered`.

`Array<T>` and `Map<K, V>` replace the older `{T}` and `{[K]: V}`, which aren't
types any more. Reading a key that a map doesn't hold gives `nil`, so `m[k]` has
type `V?`. A collection can hold `nil`, and assignment always stores:
`m[k] = nil` stores `nil` in a `Map<K, V?>` and is a compile error in a
`Map<K, V>`. Only `table.remove` takes an entry out, and `table.contains`
tells a stored `nil` from a missing key. `ipairs` over an `Array<T?>` visits
its whole length. An array grows only through methods such as `push` and `insert`:
assigning at `#a` or past it is out of bounds. The
[edition 2 types spec](../../../todo/language/edition-two-types.md) builds these.

Every array-like value coerces to `Span<T>`: an `Array<T>`, a `T[N]`, a
`string` or `bytes` as `Span<u8>`, and a foreign pointer with a length.
Library code that only reads or writes elements takes a `Span<T>`. A
`Columns<T>` cannot give out element addresses, so it shares the indexing and
iteration interfaces but not `Span<T>`.

A fixed length is a refinement on `#a` together with a no-grow constraint, not
a type. Ownership of an array's storage comes from placement and the existing
`affine` and borrow qualifiers, not from a separate array type. When `T` is
plain data an `Array<T>`'s elements are C compatible, and passing one to C
borrows a `Span<T>` that stops the array from growing while C holds the
pointer.

#### Typed literals

A `{...}` literal takes the type its context expects through that type's
`__literal`. With no expected type, a non-empty literal infers the collection
its entries name: positional entries an `Array`, keyed entries a `Map`. An
empty `{}` with no expected type is a compile error. There is no untyped table.

```nupp
local names: Set<string> = {"ada", "grace"}
local ages: Map<string, u8> = {["ada"] = 36}
local origin: Vec2 = {x = 0, y = 0}
```

```nupp:refused
local nothing = {}               -- no expected type for an empty literal
```

#### Handlers and library code

Element access and length are core operations with handlers, specialized by
element layout. Growth, insertion, removal, sorting, searching and iteration
are library code compiled through the ordinary pipeline. The features that
library code relies on, inline struct storage, untraced allocation, length
refinements and unchecked access where a refinement proves the index, are open
to user types under the same rules.

### Errors

A function that can fail in an expected way returns a typed error as its
last result, `T, E?`, where `E` satisfies the root `Error` interface, and
the caller narrows on the error slot. A panic is for a broken invariant:
`error`, `assert`, a failed checked conversion, an overflow or an
out-of-bounds index. A panic unwinds to the nearest task or worker boundary,
runs the cleanups of the scopes it leaves, and arrives there as a `Panic`
value. `pcall` and `xpcall` are removed. `error` takes one message and
nothing else: no level and no object in its place. The `raises` effect and `@raises`
documentation describe which calls can panic.
[Error handling](../../../todo/language/error-handling.md) builds this.

### Closures and module state

A closure captures a variable by value unless the variable is assigned after
capture, in which case it captures a shared cell. A module's top-level
bindings are constants unless declared mutable. Mutable module state belongs to
one worker: each worker gets its own instance, and snapshot, hot reload and
partial evaluation treat it as explicit state.

### Sharing between workers

A type is `Send` when every field is: scalars, strings, owned values, frozen
data and other `Send` types. The checker derives it, so nothing is annotated,
and a type that wraps a native handle with thread affinity opts out in its
declaration. Only `Send` values cross workers. A mutable shared value is copied,
an owned value moves, and frozen data is shared.

`freeze(takes value)` makes a deeply immutable value graph built at run time
shareable. It returns a `Frozen<T>` every worker can read with no copy and no
barrier, such as a parsed level or a lookup table one worker builds for the
rest. The checker refuses a graph with a mutable field or a reference to
mutable storage. A `Frozen<T>` is `Send`, and
[the shared heap](placement-and-collector.md#shared-immutable-heap) says how
it is stored and freed.

### Regions

`Region<T>` owns a value and what it reaches in storage freed all at once.
`region.create(build, arguments...)` builds the value, its `root` borrows
it, and dropping the region frees it. The checker refuses a store that would
let part of a region outlive it, from facts it infers, so no signature states a
lifetime. [Regions](placement-and-collector.md#regions) says how they are
placed, and the [regions spec](../../../todo/runtime/regions.md) builds them.

### Dynamic values

`any` remains for the edges: the foreign function interface, serde and plugin
boundaries. An `any` is boxed with its type, nothing converts from `any`
implicitly, and reaching a typed value from one is a checked narrowing.
Narrowing is the only operation an `any` has: it can be stored, passed and
narrowed, and fields and methods are reached on the narrowed value. Data whose
shape is only known at run time, such as a JSON document, is a typed enum
rather than an `any`. Ordinary code never sees `any` in a hot path.

### Coroutines

Calls use ordinary syntax without `async` or `await`. A suspended task
keeps logical frames and pending drops for capture. The checker already infers which functions may suspend
([suspension](../../../../docs/learn/runtime/concurrency/suspension.md),
[`nosuspend`](../../../../src/nupp/compiler/check/nosuspend.nupp)), and a
function type's `noYield` qualifier carries the fact across a module boundary.
That fact is part of a module's interface and of each function's IR, so
only a function that may suspend gets a resumable frame. A coroutine may not
yield across a foreign call. `coroutine.resume` returns the yielded values
with no leading boolean, and a panic inside the coroutine reaches the
resumer.

### Effects

The [effect system](../../../../docs/learn/language/effects.md) stays inferred,
with `@effects` as an optional checked contract. The core adds four rules.
[Effect bounds](../../../todo/language/effect-bounds.md) builds the
first three, with bounds inferred for private and sealed interfaces rather
than written, and holds `switch` guards to an observing bound;
[incremental core](../../../todo/compiler/incremental-core.md) interns the
paths.

1. **Interface methods and function types carry effect bounds.** A bound is an
   upper limit on the effects of any implementation. A record satisfies an
   interface only if each matching method stays within the bound, as `noYield`
   already works for suspension. Most bounds are inferred from the interface's
   own uses, and a call through an interface value or a function parameter
   then has the bound's effects instead of unknown ones.
2. **Effects follow their callbacks.** A higher-order function's summary is its
   own effects plus those of each function it calls through a parameter, so
   `map(items, f)` has `map`'s effects joined with `f`'s at each call site.
3. **Lua vocabulary is removed.** The `metatables` member, table `shapes`,
   name-based recognition of builtins such as `rawget` and `pairs`, and
   `.d.nupp` trusted declarations go. `shapes` remains only for a length
   change of `Array`, `Map` and `Set`. A trusted contract lives on a `cdef`
   declaration.
4. **Paths are interned.** Effect paths are identifiers interned with the
   module's other names, keyed in the incremental cache like any other fact.

`@noalloc`, `@noraise` and `@nosuspend` keep their meaning, written on a
function. Every function runs without a garbage collector. There is no
`@nogc` effect, lifetime parameter or required ownership wrapper. For the
inferred storage and call effects see the
[placement spec](../../../todo/compiler/nogc.md).
`@unsafe do ... end` is the one annotated block that
stays, and `@unsafe` on a function means each call needs `@unsafe`.

### Predicate refinements

A predicate refinement constrains a value with a predicate the compiler can
prove or check. The predicates are limited to:

- integer ranges;
- lengths of arrays, spans, strings and collections;
- non-nil;
- linear integer constraints between values, such as `i < #a`.

The checker proves them by abstract interpretation over the function's SSA
form, with no solver, and caches each function's obligations so they
invalidate incrementally. A predicate it cannot prove becomes a runtime check
at the point it is needed, never an assumption. A proved bound removes the
corresponding bounds or overflow check in native and interpreted execution.

The surface syntax for predicate refinements is owned by the language owner.
[Value contracts](../../../todo/language/value-contracts.md) writes the
part that sits on a function's signature. The existing interface `satisfies` tests, which
[refinements](../../../../docs/learn/language/types/refinements.md) documents
today, are a separate feature and keep their name.

### Compile-time evaluation

A `comptime do ... end` block whose every value is known runs on the
build host's IR interpreter, under a fuel limit and with no I/O
outside declared inputs. A function parameter declared `comptime` takes a value
known at compile time, and the function is specialized per distinct value,
cached by the value's hash, with a cap per function reported as a diagnostic.
Static and dynamic values are declared and type checked: a runtime value never
flows into a `comptime` parameter.

A comptime result crosses into the program as frozen heap data in the image,
written in the snapshot's typed encoding. Sharing, cycles, NaN, records, maps
and sets are allowed, and a value that cannot be snapshotted, such as a file
handle, cannot cross. Target facts such as pointer size, endianness and vector
width are passed in as known values, never read from the build machine. A
comptime block records what it read, so it reruns only when that changes.

### Run-time evaluation

A host with the front end and optional interpreter can check source
against its declared imports and run the resulting
[portable IR](typed-bytecode.md). It never compiles native code at run
time. A native-only host can admit compatible prebuilt plugins under host
policy. Refuse unsupported inputs before initialization.

A suspended task, including one inside a plugin, can resume on a different
supported machine with compatible definitions and resource providers.
See [portable snapshots](../../runtime/portable-snapshots.md).

### Deferred decisions

The owner accepted these defaults. The spec that builds each feature keeps
its default unless a measurement in that spec gives a reason to change it:

| Decision | Default | Before |
| --- | --- | --- |
| Worker memory model | One heap per worker; owned values transfer, immutable data is shared through the frozen region and `freeze`; shared buffers allow atomics | Workers and storage |
| Data races | Only `Send` types cross workers, derived from their fields as [Sharing between workers](#sharing-between-workers) says | Workers |
| SIMD types | Fixed widths such as `f32x4` and `f32x8`, a native-width type, and 128 bits as the portable floor | Vectorization |
| GPU subset | Plain data only: no dynamic allocation, closures or strings | WebGPU kernels |
| Hot reload | Preserve live revisions or migrate each affected frame | Hot reload |
| Integer `/` | Defined only on floats; `//` and `%` are floor division and modulo on both | Editions phase 1 |
| Half-open ranges | The numeric `for` keeps inclusive bounds; `for i in range(n)` counts 0 to `n - 1`, `range(first, stop, step)` counts from `first` and never produces `stop`, and each compiles to that loop. A step of 0 is an error | Editions phase 1 |

### Rejected alternatives

- **A generic `number`.** It hides width and boxing from the compiler and
  makes every arithmetic site a type test.
- **1-based indexing.** It disagrees with C, every native layout and every
  foreign API Nupp binds.
- **Nullable by default.** Every reference would carry a check the types
  could have removed.
- **Untyped `{}` tables.** A table that is any collection defeats layout,
  placement and the element handlers.
- **Struct reference semantics inherited from LuaJIT.** Assignment that
  sometimes copies and sometimes aliases was the main surprise the
  current struct reference rules work around.
- **Extension methods.** They make satisfaction and dispatch depend on which
  modules are loaded, which breaks per-declaration invalidation and static
  dispatch.
- **Erased generics.** They lose the types the specialized handlers need.
- **A solver for refinements.** It makes compile time unpredictable and
  conflicts with the incremental budget.
- **Separate stacks for coroutines.** A native stack cannot be snapshotted,
  and Wasm has no portable way to switch one.
- **Quoting comptime results as source literals.** It refuses sharing, cycles
  and NaN, and ties the result set to what a literal can spell.
- **General `pcall`.** It turns every call into a possible catch site and
  hides broken invariants.
- **Authority handed in as values.** `io` and `os` stay ordinary globals, so a
  function that reads a file does not need a capability passed down to it.
- **Operator methods beyond `+`, `-`, `*` and `/`.** The other operators
  always mean numbers or strings, which a reader can rely on.
- **Weak tables.** One library `WeakMap<K, V>` covers them, with no `__mode`.

### Sources

- Patrick Cousot and Radhia Cousot. "Abstract Interpretation: A Unified
  Lattice Model for Static Analysis of Programs by Construction or
  Approximation of Fixpoints." POPL 1977.
- Rastislav Bodík, Rajiv Gupta and Vivek Sarkar. "ABCD: Eliminating Array
  Bounds Checks on Demand." PLDI 2000.
- J. M. Lucassen and D. K. Gifford. "Polymorphic Effect Systems." POPL 1988.
- Philip Wadler and Stephen Blott. "How to Make Ad-hoc Polymorphism Less Ad
  Hoc." POPL 1989.
- Manuel M. T. Chakravarty, Gabriele Keller, Simon Peyton Jones and Simon
  Marlow. "Associated Types with Class." POPL 2005.
- John Keiser and Daniel Lemire. "Validating UTF-8 in Less Than One
  Instruction per Byte." Software: Practice and Experience 51(5), 2021.
