---
order: 510
title: Build system
---

# Project builds

A Nupp project is a `package.nupp` manifest naming where source lives, what the
project depends on, and which targets it produces. `nupp build` checks the
whole source set and produces what the selected target describes.

```nupp:fragment [package.nupp]
return Manifest(
    include = {"src"},
    build = {
        default = "app",
        targets = {
            app = {
                kind = "binary",
                entries = {"main"},
                stub = "nupp"
            }
        }
    }
)
```

## The manifest file

A `package.nupp` returns one `Manifest`, whose keys are written by name. It is
data: strings, numbers, booleans, tables of them, strings joined with `..`, and
names a `const` line above the `return` gives a value. It calls nothing, so
reading it reads no other file, clock or environment, and a mistake is reported
at the key it concerns. The directory that holds it is the package's root.

A project with no `package.nupp` is read from `nupp.lua`, a Lua program that
returns the same table: `return {include = {"src"}}`. Where both exist,
`package.nupp` is the one read. Examples below that show a `nupp.lua` table give
the same keys to `Manifest`.

## Source sets

`nupp build` takes no source files. It loads the manifest and checks the
project's source set: every `.nupp` under the manifest's include roots, minus
the build output.

A target with no `kind` is a library, which is its source: building one checks
its modules and records them, and produces nothing beside them, so it needs no
entry. A binary requires `entries` to say where execution starts. Entries do
not say what exists. A build compiles what the project is written in, the way a
compiler compiles a source set, rather than walking `require` edges out from an
entry.

### Target source sets

A target may narrow the initial source set with `sources`. Files and
directories use the same recursive expansion as a documentation target:

```lua
targets = {
   tool = {
      kind = "binary",
      entries = { "tool.main" },
      sources = { "src/tool/main.nupp", "src/shared" },
      stub = "nupp"
   }
}
```

The target checks and carries every selected `.nupp` and `.lua` file. It
also adds dependencies reached through a constant `require`, even when they sit
outside the selected paths. Omitting `sources` retains the whole project
source set.

A computed `require(name)` cannot add a source during the build. Its eventual
module must have been selected independently, or the built program reports an
ordinary module-not-found error when that call runs. The build does not claim
that every possible computed name is present.

Every source entry must match at least one compilable file inside the project.
The normalized set participates in the target cache key.

## Editions

The `edition` key in the manifest selects a package's language rules.
A `package.nupp` without the key is edition 2, which has the numeric and
indexing changes below, and `edition = 1` keeps the older rules. A `nupp.lua`
without the key is edition 1.

```nupp:fragment [package.nupp]
return Manifest(
    edition = 1,
    include = {"src"}
)
```

The edition belongs to the package, not to a file: every module under the
package's include roots is checked and lowered by it, and a module never
chooses its own. Dependencies and the standard library
use their own editions, so a package moves to edition 2 without
waiting for the code it calls.

Edition 2 has no `number`. A binding is an integer or a float of a named width,
and the checker refuses `number` with a fix that writes the type its
initializer implies: `i64` for an integer and `f64` otherwise (`NUPP2152`). The
sized types take short names, `i8` to `i64`, `u8` to `u64`, `f32` and `f64`,
and the edition 1 names such as `int32`, `float64`, `integer` and `float` are
refused with a fix that writes the short one (`NUPP2153`).

A numeric literal is an exact constant that takes the type it meets, and `i64`
or `f64` when nothing expects one, so `local count = 1` is an `i64` rather than
a `number`. A constant the type cannot hold is an error at the literal
(`NUPP2155`), judged on its digits over the whole `i64` and `u64` range:

```text
local mask: u32 = 4294967295
local wide: u64 = 18446744073709551615
```

Every number type is an ordinary value in edition 2: a local, a parameter, a
result or a field may be a `u8` or an `f32`. `+`, `-`, `*` and unary `-` stop the
program with an error where the result leaves the type, and `f32` arithmetic
rounds to `f32`. `<<` drops the bits that leave the type.

Nothing converts by itself. An operator takes two operands of one type, and
mixing two is refused with a fix that writes the conversion (`NUPP2171`). Call
the type to convert:

```text
local count: i32 = 3
local scale: f32 = 0.5
local half = f32(count) * scale
local low = math.u8.wrap(300)       -- 44, the low eight bits
local most = math.u8.saturate(300)  -- 255, the nearest u8
local bad = u8(300)                 -- refused; for a variable, an error when it runs
```

`i32(x)` stops the program when `x` does not fit. Converting a float to an
integer drops its fraction, and `i32` of a NaN or an infinity stops the program,
where `math.i32.wrap` gives 0 and `math.i32.saturate` the nearest end of the
range, or 0 for a NaN. Converting to `f32` or `f64` rounds to the nearest value.

`/` divides floats. Between integers it is refused (`NUPP2172`), with fixes that
write `//`, which rounds down, or a conversion to `f64`.

A struct is a value in edition 2. Binding it to a name, passing it, returning it and
storing it in a record, a table or a variable each give the new place a copy, and a
loop variable is a copy of its element. A struct is built from its field names:

```text
local struct Point
    x: i64
    y: i64
end

local a = Point(x = 1)
local b = a
b.x = 2                             -- a.x is still 1

local function reset(exclusive p: Point): nil
    p.x = 0
end
reset(a)                            -- a.x is 0
```

A method changes the struct it is called on, an `exclusive` parameter changes the
caller's, and `line.to.x = 3` changes `line`, since none of them gives a struct a new
place. A closure shares the variable it captures. Two structs are equal when their
fields are, or as their type's `__eq` says. Other operators call the struct's method,
such as `__add` for `+`. The compiler leaves out a copy that no
program can notice, so passing a struct to a function that only reads it costs nothing.

`table.Array` is gone (`NUPP2176`). An `Array<T>` keeps its elements side by side,
structs included, and lends them where a `Span<T>` is borrowed or as `a:span()`. A
`Columns<T>` keeps each field of a struct in a column of its own:

```text
local particles = Columns<Particle>(count = 1000)
for i = 0, #particles - 1 do
    particles[i].x += particles[i].dx
end

const rows = particles:read()       -- a view to keep: rows.x is a column
```

A `{}` takes the type its destination expects. An empty one bound to a local
with no annotation has none, and is refused with a fix that writes the
annotation its first use implies, such as `Array<string>` for a local appended
strings (`NUPP2154`). An empty `{}` filled by name, with functions or with more
than one field, is a shape and needs none. Also refused is an empty `{}` a
function returns with no declared result, whose fix declares one.

A literal that nothing expects a type of is a collection: `local a = {1, 2}` is an
`Array<i64>` and `local m = {["a"] = 1}` a `Map<string, i64>`. One whose fields are all
names, such as `{x = 1}`, keeps the type of each field, and one with both elements and
keys is refused.

`Array<T>` and `Map<K, V>` are how edition 2 writes the types edition 1 writes as `{T}`
and `{[K]: V}`, which are errors in it (`NUPP2173`). An array grows by `push` and
`insert` and shrinks by `pop` and `remove`, a map gives up a key by `remove`, and
`for i, x in a` and `for k, v in m` walk them. The ways edition 1 does each are errors
on them whose fix writes the method (`NUPP2174`).

A signature from an edition 1 module, the standard library's among them, still takes and
gives tables. A literal passed to one makes a table, and a table it returns is indexed
from 0 and walked by `ipairs`. An array is not one of those tables, so passing it is an
error that names the copy to write, `a:toList()` (`NUPP2175`).

A `comptime` block and an `@comptime` function have only tables. `{T}` and `{[K]: V}` are
not errors in them, and a literal there makes a table.

Edition 2 counts positions from 0. `a[0]` is the first element of an array, a tuple or a
list from an edition 1 module and `a[#a - 1]` the last, while `#a` still counts the
elements. A list keeps the storage edition 1 reads, so it crosses between the editions
unchanged, and `list[#list] = v` appends to it. `for i, v in ipairs(a)` binds `i` from 0, as does the iterator
`ipairs(a)` returns elsewhere, and the positions passed to `table.insert`,
`table.remove`, `table.move`, `table.concat`, `table.unpack`, `select`,
`string.sub`, `string.byte`, `string.find`, `string.match`, `string.index`,
`string.rindex`, `string.codes`, `utf8.codepoint`, `utf8.decodeat`,
`utf8.decodebefore` and `utf8.offset` count from 0, with a negative constant
still counting from the end. What `string.find`, `string.index`,
`string.rindex`, `string.codes`, `utf8.decodeat`, `utf8.decodebefore` and
`utf8.offset` report counts from 0 too, so a match `string.find` reports
is the range `string.sub` reads. A constant pattern with a position capture,
`()`, whose answer would count from 1, is refused (`NUPP2156`). A position held as
an integer does not cross an edition boundary: an edition 1 offset passed to
edition 2 code is one off.

Edition 2 strings are text: valid UTF-8. A string an edition 2 module makes
from bytes, with `string.char` or a bytes value's `tostring()`, reads from a
file, with `io.read`, `io.lines` or an open file's `read` and `lines`, or
receives from a C function as a `cstring`, is checked where it is made, and one
that is not UTF-8 raises an error there that names `bytes`, where binary data
belongs. A literal that is not UTF-8, such as `"\xe9"`, is an error where it is
written (`NUPP2170`). A string made from other strings is text already.
Edition 1 strings hold any bytes.

### Migrating to edition 2

`nupp migrate --edition 2 [PACKAGE]` rewrites a package, the current directory
by default, from edition 1 to edition 2. It checks each module by edition 1 and
rewrites, from the checked types:

- `for i = 1, #t do` to `for i = 0, #t - 1 do`, when every use of `i` in the
  body is an index of `t` or of another array, plus or minus a constant;
- `t[#t + 1] = v` to the append `t[#t] = v`;
- a constant position, `#t` and `k + n` or `k - n` used as a position, as an
  index or as an argument to a library position function, one less;
- `number` to the type of the values that reach it, the long sized names to the
  short ones, and an empty `{}` to the annotation its use implies, as edition
  2's fixes for `NUPP2152`, `NUPP2153` and `NUPP2154` write them;
- `{T}` to `Array<T>` and `{[K]: V}` to `Map<K, V>`, an append to `push`, and the other
  uses `NUPP2174` refuses to the methods its fix calls;
- an operand or value of another number type to the conversion `NUPP2171`'s fix
  writes, and `a / b` over integers to `f64(a) / f64(b)`, the number edition 1
  computes;
- a local made with `string.char` or `string.rep(string.char(b), n)` whose every
  use reads a byte, its length or a byte slice to a `bytes.Buffer` holding the
  same bytes, with `s:byte(i)` read as `s:readu8(i - 1)` and `s:sub(i, j)` as
  `s:readstring(i - 1, j - i + 1)`, since a buffer's offsets count from 0.

The positions `string.find`, `utf8.decodeat` and `utf8.decodebefore` report
are left alone where every use of them is a library position or a test of
whether there was one, since both sides move together. Every other site that
edition 2 reads differently is reported as a `NUPP2157` warning with its rule
(`loop`, `position`, `bytes`, `sized`, `constant`, `width`, `struct`, `table`,
`method`, `list`, `groups` or `manifest`) and its reason, and is
left as it was: a position held in a name the tool cannot follow, a numeric key
into a table with no declared type, a string made from bytes, a file read or C
that is used as more than bytes, a literal that is not UTF-8, a long sized name
the package declares as a type of its own, which edition 1 read as the builtin,
a constant no edition 2 type holds, and a struct that edition 2 copies where one of
the two sides is changed afterward, where a function changes a parameter it takes, or
where one returns a struct that outlives the call, a table used as both a list and a map, a
list that holds `nil`, and an array passed where an edition 1 module takes a table.

The `groups.lua` in the package's `tests` directory is renamed `groups.nupp`
when it checks as Nupp and reads the same in both editions. Otherwise it stays, and the `groups` warnings
say what is in the way.

The manifest takes `edition = 2`, so
the tool run on its own output finds an edition 2 package and changes nothing.
`--dry-run` reports the same plan without writing.

## Targets and outputs

A target names its kind, where execution starts, and the inputs it needs:

```lua
build = {
   outDir = "build",
   default = "app",
   targets = {
      app = {
         kind = "binary",
         description = "Build the application",
         entries = { "app.main" },
         stub = "nupp",
         output = "build/app",
         resources = { "src/app/*.json" },
         dependencies = { "fast", "codec" }
      }
   }
}
```

Choose the output your project needs.

| Kind | Builds |
| --- | --- |
| none | A library: its modules are checked and recorded, and nothing is written beside them |
| `binary` | A launcher, a matching `.core` directory and any required libraries for the build host |
| `docs` | A documentation site; see [Documentation targets](#documentation-targets) |

Entries are optional for a library and required for a binary, whose first entry
is the module it starts in. They may be module names or `.nupp` paths. A
binary's `stub` must be `"nupp"`, and `output` names the executable, by default
`<outDir>/<target>` with the platform's executable suffix.

For an existing `modules`, `bundle` or `component` target, remove the target
if the project is a library. For an application, use `kind = "binary"` and
`stub = "nupp"`.

### Browser host

A target's `host = "browser"` checks it against the services a browser host
provides; `nupp build --host browser` overrides the manifest for one
invocation. Nothing builds a program a browser runs.

A target's `dependencies` are names, declared once at the top level of the
manifest and shared by every target that lists them:

```lua
dependencies = {
   fast = {
      kind = "c",
      sources = { "native/fast.c" },
      bindings = { header = "native/include/fast.h" }
   }
}
```

Each kind has its own keys: see [C dependencies](#c-dependencies),
[rock dependencies](#rock-dependencies), and
[type dependencies](#type-dependencies). Dependency acquisition and usage are
separate: target dependencies ship with the target, `compileDependencies` are visible
only while compiling, and a dependency selected by `generators.*.using` is a host
tool. See [code generators](code-generators.md) for build-time generation.
`nupp test` uses the default target and bundled runner. The optional `test` action names a
different target to build first, and `argv` replaces the runner:

```lua
test = {
   build = "app"
}
```

See [testing.md](testing.md) for what that command is handed and how its
results are reported.

### Resource destinations

A binary carries its resources inside it, as the `nupp.embedded` table its
modules read them from. Resource globs preserve paths relative to the nearest
include root. A resource table gives one source an explicit target-relative
destination when its runtime lookup is relative to another module:

```lua
resources = {
   {
      source = "src/public/schema.nupp",
      output = "app/data/schema.nupp"
   }
}
```

## Manifest validation

The manifest is validated before builds, checks, tests, and task queries.
Validation covers dense string arrays, required target inputs, supported
dependency kinds, named target and dependency references, and dependency
cycles. Configuration errors name the invalid field before any build work starts.

Every table in the manifest takes a closed set of keys, and one that is not in
it is refused by name, with the nearest valid name when there is one:

```text
nupp: build.targets.site has no key "custmCss"; did you mean "customCss"?
```

The sets cover the top level, the build section, every target, a docs target's
pages, `test`, `tasks`, `selfHost`, `fmt`, and each dependency. A dependency is checked against the
keys its own kind reads, since what a C build takes and what a rock takes have
almost nothing in common. Keys beginning with `_` are the build's own, folded
in from a command's options; a manifest has no reason to write one.

## Listing targets

`nupp task --list` lists the manifest's build targets, default or configured test action,
self-host and fixpoint action, and any named `tasks` entries, and marks the
default build target. `nupp task --list <name>` prints the effective target
configuration, including manifest-level defaults such as `outDir`. Both forms
accept `--format json`, or `--json`, for build-tool integration; text is the
default.

```bash
nupp task --list
nupp task --list --json app
nupp task docs-serve
```

A named task also runs with `nupp task <name>`. See [tasks.md](project-tasks.md) for
the manifest shape a task takes.

## Removing build output

`nupp clean` removes the output paths of every configured target;
`nupp clean --target <name>` limits removal to one target. `--dry-run` prints
the paths without changing them. Clean rejects absolute paths, parent
traversal, and the project root before removing anything.

## Native facilities

The compiler supplies the runtime for a `binary` target. Standard library
facilities do not need entries in `dependencies`. Declare the C libraries
your own bindings need under [C dependencies](#c-dependencies).

### Output and signing

`--output` (`-o`) temporarily replaces the target's output directory. The
binary and the libraries built beside it move together; an explicitly
configured `output` path keeps its file name and lands in the new directory.

Keep the launcher and its matching `.core` directory together. On Windows,
keep the DLLs the build places beside the executable as well. See
[Distribution](../../reference/distribution.md) for the package layout.

A binary builds for the machine building it, and a target's `platforms` list or
`--platform` is refused:

```text
nupp: a binary builds for the machine building it; VM programs for another platform are not available
```

### Target capability profiles

A target profile says what a destination admits, as distinct from what its
pointers are: whether it has a dynamic loader, working FFI callbacks, a VM that
resolves default-namespace symbols out of the process image, and a toolchain
that produces static archives. Every publicly modeled triple has a built-in
profile and answers yes to all of them, except `wasm32-unknown-emscripten`,
which has no native archive.

Two source constructs are refused the same way, as
[NUPP2904](../../reference/diagnostics.md). A `cdef ... from "name"` asks the platform to load a
library, so a target with no loader rejects it; the same C is reachable through
the default namespace, which is what a static link puts there. An `ffi.cast` to
a function type asks the VM for a callback trampoline, so a target that
allocates none rejects it before the `@unsafe` question. `@unsafe` says the
author accepts what a callback costs rather than that the destination can make
one. A target nothing describes refuses nothing.

### Native artifacts

Ship the shared libraries that the build places in the program package
or beside the launcher. See [Distribution](../../reference/distribution.md#limits)
for the files a package needs.

## Documentation targets

A `kind = "docs"` target runs the parse-only documentation generator through
the same `nupp build --target` interface:

```lua
docs = {
   kind = "docs",
   sources = { "src" },
   format = "both", -- site, markdown, or both
   outDir = "build/docs",
   title = "Project API",
   includePrivate = false,
   github = "https://github.com/example/project",
   logo = "images/project.svg",
   public = "docs/public",
   customCss = "docs/site.css",
   pages = {
      { glob = "docs/**.md" }
   }
}
```

The keys the target itself reads:

| Key | Effect |
| --- | --- |
| `sources` | Roots the API reference is read from |
| `format` | `site`, `markdown`, `json`, or `both` |
| `outDir` | Where the rendered output is written |
| `title` | The site's own title |
| `name` | Brand name beside the logo, when it differs from `title` |
| `description` | One line for the home page and the `llms.txt` index |
| `github` | Repository link in the header |
| `logo` | Image for the header brand, replacing the default mark |
| `favicon` | Icon linked from every page |
| `public` | Directory copied to the output root, for images and downloads |
| `customCss` | Stylesheet appended after the default theme |
| `includePrivate` | Renders what privacy rules hide: unexported declarations, internal modules, and private members |
| `pages` | Handwritten pages: a `glob` over a tree, a `directory`, or one `source` at one `path` |
| `diagnostics` | The generated diagnostic index, and the page it is appended to |
| `stdlib` | The combined API reference and builtin declarations |
| `dependencies` | Rocks to install before rendering |

The appended `customCss` overrides the documented `--nuppdoc-*` custom
properties without changing other documentation targets. A page entry also
takes `redirects` for the routes it used to answer at, and `layout = "home"`
for a landing page, whose hero and feature showcase are written in the page's
own Markdown. See [doc.md](../tooling/documentation.md) for doc comments, page syntax, privacy
rules, and what each output format writes.

### Page trees

A page entry may name a `glob` instead of a `path` and a `source`. It then
stands for every Markdown file the pattern matches, each published where it
sits: `docs/learn/projects/build.md` answers at `guides/build`, and an `index.md` names
the directory holding it rather than a route ending in `index`. `base` is the
directory routes are named from, defaulting to the fixed part the pattern opens
with, and `exclude` drops files the tree holds and the site does not publish.

```lua:fragment
{
   glob = "docs/**.md",
   exclude = { "docs/drafts/**.md" }
}
```

What a path cannot say, the page says in a frontmatter block of `key: value`
lines between `---` fences:

| Field | Effect |
| --- | --- |
| `order` | Where the page sits in the navigation |
| `title` | What navigation calls it, when its heading is not what to call it |
| `redirects` | Routes it used to answer at, separated by commas |
| `layout` | The layout it renders under, `home` being the one that differs |

The sidebar follows every segment of a route, in the order their first page
appears, so one `order` per page settles the order of sections and pages at
each level. A page that names none follows the pages that do, in the order the
directory lists them. A page that names no `title` and carries no heading is
titled by the module it documents, which is what a module overview wants and
how it stays correct when the module is renamed.

A page whose route a `directory` entry already publishes is left to that entry,
and so is the file the `diagnostics` index opens with. Sweeping a tree does not
publish either one twice.

### Page directories

A page entry may name a `directory` instead of a `source`. The entry then
stands for every `.md` file under that directory, published at `path` followed
by the file name without its extension, plus an index generated at `path`
itself. A document is published by existing, so nothing has to be added to the
manifest when one is written.

```lua:fragment
{
   path = "adrs",
   title = "ADRs",
   directory = "docs/adrs"
}
```

Each document may open with a frontmatter block of `key: value` lines between
`---` fences. `title` names the document, falling back to its first heading and
then to its file name. Every other field is rendered under the heading, so a
`status:` line appears on the page and in the generated index without being
written into the prose. A value may be quoted, and the quotes are dropped.

A file name beginning with digits and a hyphen, such as `0001-process.md`,
carries that number as the document's identity. The number is shown without its
padding and prefixed with the entry's `title` made singular, so a collection
titled `ADRs` titles its first document `ADR 1`.

`index.md` is the collection's own page rather than a document in it. Its prose
opens the index and the table of documents is generated below it. Links between
documents are written as ordinary relative Markdown links and are resolved to
routes like links in any other handwritten page.

Only the index appears in the navigation; its documents are reached from it. A
collection may therefore sit inside an existing section, so
`path = "reference/adrs"` puts one under Reference without filling that
section's sidebar with every document it holds.

## Cache and failure behavior

One rule covers every cache here -- the build state, the check state, the value
stores under `build/cache`, the module graph and the prelude image: nothing is
migrated. Each is keyed on the compiler that wrote it and
on a marker naming its own shape, and any mismatch, missing file or failed
decode is a miss that costs cold work, never an error and never a different
answer. The markers are spelled differently from store to store (`version`,
`FORMAT`, a stamp such as `checks/1`), which says nothing about how they behave.
Artifacts another process reads back are versioned differently; see
[Versions](../../reference/distribution.md#versions).

Build state is JSON in `outDir/.nupp-state.json`. Cache keys cover source
content, configuration, compiler artifacts, native tool versions, flags,
target settings, and dependency inputs, and each module's record also covers
the files it read while being checked, such as a `cheader` header and what that
header includes, so editing only the header rechecks the module that reads it.
Generated files are rewritten only
when their content changes. A missing or malformed state file causes a cold
build.

Warm builds reuse checked module records across processes. A source edit
rechecks that module; dependents are only invalidated when its exported
interface fingerprint changes. Changes to project-wide type
declarations invalidate the project index, while body-only edits preserve it.
Deleting the state file, changing compiler or configuration inputs, or
modifying an emitted artifact safely falls back to the required cold work.

A binary's launcher selects the generation the build wrote. The generation
name depends on the program bundle and the files that run it.

### Compiler identity

"Changing the compiler" means changing the part of it that computes the answer
being reused, not changing any part of it. Module artifacts are keyed on what
compiling a module reaches; parsed headers on the parser; formatting verdicts
on the formatter; comptime type blueprints on the checker. Each is the digest
of that module and everything it requires, read off the compiler's own tree, so
a new command, a language-server change, or an edit to a diagnostic's prose
leaves all four reusable. Anything that cannot be read that way, such as a
compiler that is one bundled file or a `require` naming a computed module,
falls back to the digest of the whole compiler, which invalidates more than it
has to and never less.

### Shared content caches

Two of these stores hold answers about content rather than about a project: a
file's header and its formatting verdict are the same answers wherever the file
is. `NUPP_CACHE_DIR` names one directory for them, which is what a run making
many small projects wants, the test suite being one that makes a project per
case, so the second project starts from what the first worked out.

```bash
NUPP_CACHE_DIR=/tmp/nupp-cache nupp check
```

The build state is not moved by it: its records are keyed by module name, so
two projects sharing them would read each other's modules.

### Write ordering

The checker finishes before any output is changed. Each file is written
through a sibling temporary file, state is saved after the artifacts, and
`.nupp-complete` is written last. A build removes the marker before it writes
anything, so a marker beside the outputs says the last build finished.

## Build progress and timing

A build run from a terminal names the module it is working on and how far
through the source set it is, on one line it rewrites in place:

```text
  [ 74%] [122/164] checking src/nupp/compiler/check/calls.nupp
```

It finishes with how long it took, where that time went, and which modules cost
the most of it:

```text
built app in 2.4s: 2 compiled, 0 reused
  bundle 1.9s  generate 251ms  other 193ms
  slowest
    main  1ms
```

Time is accounted as a timeline: one activity is current at any moment, so
switching closes the one before it and the activities add up to the run rather
than overlapping it. They are `scan`, which is deciding what can be reused,
`check`, `resolve`, `generate`, `write`, `persist`, `dependencies`, `bundle`,
which covers preparing the program bundle, and `other` for what is
left over. A warm build that compiles nothing still
reports `check`: deciding a module can be reused consults the exported call
guarantees of the modules it depends on, and answering that is a check.

Per-module numbers are exclusive. A module's check reaches its imports through
the query graph, so the time those take is charged to them rather than to
whichever module reached them first. Otherwise the slowest module would be
whichever one the build happened to start with.

`nupp check` narrates on the same terms, saying `checked` where a build says
`built`; see [cli.md](../../reference/cli.md#check-progress).

Nothing is written unless standard error is a terminal, so a build driven by a
script is as quiet as it has always been. `--progress=always` reports anyway,
`-q` reports nothing, and `NUPP_PROGRESS` says the same thing with `always`,
`never` or `auto` for the builds nothing passes a flag to. `nupp build --json` carries the same
numbers in a `timing` object rather than writing a report.

## Type dependencies

`kind = "types"` supplies checker-only declarations. A type dependency is
ambient for the whole project, rather than named by a build target: Nupp reads
it while checking, but never executes it, adds it to `package.path`, or copies
it to the output.

```lua
host_api = {
   kind = "types",
   format = "luacats",
   source = {
      git = "https://example.com/host-api.git",
      rev = "<full commit id>",
   },
   path = "library",
}
```

The first supported format is `luacats`. Its Lua files are parsed as annotated
declarations, so a definition of a global becomes available to Nupp source
without a local adapter. The Git revision is mandatory and must be
a full commit id. Nupp caches the checkout under `.nupp/deps/<name>`, and
`nupp check`, `nupp build` and the language server all resolve the pinned
revision before checking, so an editor and a build agree about what the project
declares.

Future type providers use the same `kind = "types"` lifecycle and choose their
reader through `format`, so a Teal importer does not need a separate dependency
system.

## C dependencies

Project source can bind a dependency through its logical name, without a
generated binding. See [c-interop.md](../runtime/c-interop/index.md#logical-libraries)
for project-owned libraries, runtime dependencies, and relocation.

`kind = "c"` supports local sources, `pkgConfig`, compiler and linker flags,
include directories, exact-revision Git sources, and shared or static linkage:

```lua
zstd = {
   kind = "c",
   source = {
      git = "https://github.com/facebook/zstd.git",
      rev = "<full commit id>"
   },
   path = "lib",
   sources = { "*.c" },
   bindings = { header = "zstd.h" }
}
```

`pkgConfig` may be one package name or an array when a native library uses
several installed APIs, such as `{ "libpng", "zlib" }`. The packages are
resolved together so their compiler and linker flags reach the same build.

Set a dependency's `cc` to select its C compiler. The default is `cc` from
`PATH`, with `gcc` as the fallback on Windows when it is installed. A build
that produces a static archive uses the archiver reported by the compiler or
falls back to `ar`.

Fetched Git trees live under `.nupp/deps` and require an explicit revision.
C dependencies default to `linkage = "shared"` and emit a `.so`, `.dylib`, or
`.dll` under `outDir/lib`. `linkage = "static"` emits `lib<name>.a` instead,
while `linkage = "both"` emits both from one set of compiled objects:

```lua
image = {
   kind = "c",
   linkage = "both",
   sources = { "native/*.c" },
   bindings = { header = "native/image.h" }
}
```

The shared artifact remains the one a generated binding loads. A static
artifact is a linker input: another C dependency can name this dependency and
will link the archive into its own shared library. Binary targets use the
shared library, copied beside them.

`output` renames the sole artifact for `shared` or `static`; with `both`, it
names the shared artifact. `staticOutput` independently renames the archive and
is most useful with `both`. Both default paths are under `outDir/lib`.

A configured header is passed through `import-c`, and the resulting Nupp module
is placed under `outDir/generated` so it participates in normal module
resolution. A static-only binding without a `bindings.library`, `load`, or
`pkgConfig` override declares symbols in the process namespace for a host that
links the archive; an ordinary Nupp-produced sidecar should use `shared` or
`both` so the binding has a loadable library.

`sources` and `headers` are path globs: `*` and `?` stay inside one component,
while `**/` matches zero or more directories. `pkg-config` output honors shell
quotes and backslash escapes, but is never expanded or executed by a shell.
Static linkage asks `pkg-config --static` for the transitive flags that must
travel with an archive.

### Target-indexed prebuilt C artifacts

A library publisher can provide authenticated shared, static, or paired
artifacts per target triple instead of asking an application build to compile
the library again:

```lua
image = {
   kind = "c",
   linkage = "both",
   bindings = { header = "include/image.h" },
   artifacts = {
      ["aarch64-apple-darwin"] = {
         shared = {path = "prebuilt/macos/libimage.dylib", sha256 = "<64 hex>", size = 12345},
         static = {path = "prebuilt/macos/libimage.a", sha256 = "<64 hex>", size = 23456}
      }
   }
}
```

Selection uses the build's `layoutTarget`, or the modeled host triple for an
ordinary host build. The file is read from the dependency root, authenticated,
and staged under the same output name a source build would use. A generated
binding selects `shared`.
Sources remain a fallback for triples without a matching artifact set. Prebuilt
artifacts cannot request a generated macro/inline bridge, since that bridge must
have been compiled into the published library already.

### Header-only C dependencies

An API made entirely from `static inline` functions and function-like macros has
no native symbol to load. Opt its binding into a generated bridge; no
empty `.c` source is required:

```lua
image = {
   kind = "c",
   includeDirs = { "native" },
   headers = { "native/**/*.h" },
   cflags = { "-std=c11", "-Wall", "-Werror" },
   cppflags = { "-DIMAGE_FAST=1" },
   bindings = {
      header = "native/image.h",
      bridge = true,
      macros = {
         IMAGE_CLAMP = {
            parameters = { "int32", "int32", "int32" },
            result = "int32"
         },
         IMAGE_IGNORE = {
            parameters = { "int32" }
         }
      }
   }
}
```

The binding keys have separate jobs:

| Key | Effect |
| --- | --- |
| `header` | Header to preprocess and import; required for generated bindings |
| `library` | Override the library name or path written into generated `cdef` declarations |
| `output` | Override the generated Nupp module path |
| `bridge` | Wrap eligible named `static inline` definitions from `header` |
| `macros` | Wrap only the listed function-like macros using explicit signatures |

Each macro recipe requires a dense `parameters` array. `result` is optional;
omit it for a void wrapper. The accepted value forms are `boolean`, `float`,
`number`, `integer`, `int8` through `int64`, and `uint8` through `uint64`.
Recipes do not accept pointer forms, varargs, or arbitrary C declarator text.
`bridge` controls inline discovery; a `macros` table can request macro wrappers
independently.

The header above is then consumed under the dependency name:

```nupp:fragment
local image = require("image")

local tripled = image.image_triple(14)
local clamped = image.IMAGE_CLAMP(20, 2, 8)
image.IMAGE_IGNORE(clamped)
print(tripled) -- 42
```

For the default `outDir`, a macOS build writes:

```text
build/generated/image.nupp
build/generated/image_bridge.c
build/lib/libimage.dylib
```

Linux uses `libimage.so`; Windows uses the platform DLL name. The generated
binding names that library `@lib/libimage.dylib`: a leading `@` is resolved
against the module that loads it rather than handed to the platform loader, so a
copied or moved output tree still finds it. A binary is one file someone carries
somewhere, so the build puts a copy of the library beside it. A `bindings.library` override, a `load` naming a library already
installed, and a `pkgConfig` package are written through unchanged, since none
of them are part of what the build ships.

The generated translation unit includes the original header and exports only
deterministic private wrapper symbols. It is compiled with the dependency's
`cc`, `includeDirs`, `cflags`, `cppflags`, package flags, and linker inputs,
then installed into the same shared library as any ordinary `sources`. A
dependency containing only bridge wrappers still produces the library.

The dependency cache includes the header, source and bridge bytes, macro
recipes, compiler identity, flags, package flags, child dependencies, and
manifest configuration. A changed header or recipe regenerates both the module
and bridge. The binding's named header is tracked automatically; list its local
include closure under `headers` as above so a transitive header edit also
invalidates the native artifact. Disabling `bridge` and removing `macros`
produces no bridge source, compiler invocation, or bridge-only library.

Macro arity and type recipes are validated before a generated binding is
installed. The C compilation then validates the original macro expansion and
inline bodies under the selected flags. Either failure stops the dependency
build; compiler-failed generated source remains inspectable, but no successful
target may consume it. See [Calling C
safely](../runtime/c-interop/index.md#header-only-functions) for a complete header,
bridge emission, inspection output, ownership refinements, and the
supported boundary.

## Rock dependencies

`kind = "luarocks"` installs a Lua library with LuaRocks. Nothing is built and
nothing is generated: what the provider produces is a populated tree and the
two search-path entries that reach it.

```lua
dependencies = {
   -- From the LuaRocks server, at the version named here.
   penlight = {
      kind = "luarocks",
      version = "1.14.0-3"
   },
   -- From a rockspec in the project, for a library upstream does not publish.
   mylib = {
      kind = "luarocks",
      rockspec = "rocks/mylib-1.0-1.rockspec"
   },
   -- From sources that ship with the project: `luarocks make`, no fetch.
   tinyrock = {
      kind = "luarocks",
      rock = "tinyrock",
      path = "vendor/tinyrock",
      rockspec = "vendor/tinyrock/tinyrock-1.0-1.rockspec"
   }
}
```

A rock must be pinned by one of those three, a `version`, a `rockspec`, or a
`path`, and a manifest that pins none of them is refused before any build work
starts. Naming both a `version` and a `rockspec` that declares a different one
is refused too. A rock does not list `dependencies` of its own: LuaRocks
resolves what a rock needs, which is the reason to use it.

A `version` pins a name, and the server decides which bytes it stands for. A
rockspec in the project pins the bytes: when its `source` names an archive by
URL and gives its `md5`, LuaRocks refuses an archive with another digest before
unpacking it, and the rockspec itself is pinned by the commit that carries it.

`rockDependencies = false` passes `--deps-mode=none` when an upstream rockspec's
dependency list is deliberately unsuitable. The target must name separately
pinned rock dependencies before that rock; Nupp does not infer or replace what
was disabled. This is an escape hatch for taking ownership of a dependency
boundary, not an unpinned-install mode.

| Field | Meaning |
| --- | --- |
| `rock` | The rock's name, when it differs from the dependency's |
| `version` | The exact version to install |
| `rockspec` | A rockspec in the project to install from |
| `path` | A directory to build in place with `luarocks make` |
| `bundle` | Globs naming the modules a binary carries |
| `tree` | Where to install, `.rocks` by default |
| `luaVersion` | The tree's Lua version, `5.1` by default |
| `luaDir` | Where the Lua headers and libraries live |
| `server` | An additional rocks server to fetch from |
| `luarocks` | The LuaRocks executable, `NUPP_LUAROCKS` or `luarocks` by default |
| `rockDependencies` | `false` installs the rock without its declared dependencies |

Rocks install into the project's `.rocks` directory. `luaVersion` configures
LuaRocks. Use `luaDir` or `NUPP_LUA_DIR` to locate the interpreter's headers
and libraries.

What a Nupp program uses from a rock is its Lua modules, which are compiled
with the program. The VM has no Lua C API, so a rock's C modules do not load in
it.

A pinned rock already installed at the version asked for is left alone, so a
warm build reaches for nothing. A rock built from `path` is remade whenever its
sources change, which is what the fingerprint is for.

`nupp test` puts the tested target's trees on `LUA_PATH` and `LUA_CPATH` for
the test command, ahead of what is already there and without replacing it, and
`nupp task` does the same for a task that names a build target.

An installed rock may also carry typed module declarations in its versioned
`nupp/` directory, which the checker reads as it reads a project's own.

### Carrying a rock into a binary

The `bundle` field selects modules to include in the program. Its globs
match paths in the installed rock tree.

```lua
penlight = {
   kind = "luarocks",
   version = "1.14.0-3",
   bundle = { "pl/**.lua" }
}
```

Each selected file is carried under the name `require` would have found it by
in the tree, so `pl/stringx.lua` becomes `pl.stringx`, and a `foo/init.lua`
becomes `foo`. The same `require` therefore resolves in a checkout and in a
packaged program. A project module of the same name stays the one the program
runs.

Named rather than swept, because a rock tree also holds test scripts,
command-line programs and documentation that nothing will ever ask for. A rock
with no `bundle` is installed and not carried, which is the right answer for
anything only the build itself uses.

## Self-hosting

A self-hosted compiler cannot compile its own sources until some other compiler
has, so `selfHost` says where that other one comes from. `selfHost.bootstrap`
names a command, run from the project root, whose last line of output is the
directory of the stage-zero seed; `selfHost.target` is the target that
rebuilds the compiler.

`nupp fixpoint` runs the command, then builds the compiler three times: the
seed builds stage one, stage one builds stage two, and stage two builds stage
three. Stages two and three must be byte identical.

Three stages rather than two, because the first one is not a claim about
anything. The seed is a different compiler -- an earlier build, on purpose --
so stage one is these sources as that compiler builds them. Stage two is the
first compiler built by code the current sources describe, and stage three is
stage two doing it again. Their being identical says the compiler is a fixed
point of itself rather than of whatever happened to build it.

This repository's `selfHost.bootstrap` is `scripts/toolchain stage0-seed`,
which fetches the core seed pinned in `scripts/toolchain.pins` and verifies it
against the digest committed beside it. The cost of that is two rules on these
sources: they may only use language features the pinned seed already
understands, and the runtime must keep loading its format. A feature reaches
them after a seed that understands it is pinned.

The build system's own implementation lives under the internal
`nupp.tools.build.*` namespace in `src/nupp/tools/build/`, with `project`
owning orchestration. What it shares with the compiler stays in
`nupp.compiler`: `hash` owns cache digests, `fingerprint` the stamps they are
kept under, and `process` argv-based subprocess execution.
