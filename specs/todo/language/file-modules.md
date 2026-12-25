---
category: Language
---

# Every file is a module

## Design

Status: follow-up to the grammar tightening that reserved `continue`, `export`,
`global`, `interface`, `sealed`, `struct` and `switch` in `.nupp` files and
removed `global` declarations.

### Why this plan

A `module` line repeats what the file's path already says: the declared name
must equal the name derived from the include root. It also switches a file into
declared-module mode (`export`, the compiler-built export table, cycle-aware
grouped checking, qualified paths), which every `src` file wants. Making that
mode the only one leaves one way to write a module and nothing to grep for.

`cdef` stays contextual for now because `ffi.cdef` is LuaJIT's C declaration
call. Reserving the word means renaming that call.

Both changes wait on the pinned stage-zero compiler: it builds `src`, so `src`
keeps its `module` lines and its `ffi.cdef` calls until the pin moves past the
release that makes them optional.

### Rules

- A `.nupp` file is a declared module named after its path. A `module` line is
  accepted while it matches and then refused with a fix that deletes it.
- Module documentation is the file's leading doc comment.
- `return value` at the end of a file is the module value, replacing
  `export = value`; a file that returns a value cannot also export runtime
  declarations (`NUPP2143`).
- A file outside every include root, such as a test or a script, is an
  anonymous module: the same scope rules, no importable name.
- `ffi.declare` is the C declaration call. `cdef` is reserved.

## Tasks

- [ ] `modules-implicit` Make the module line optional (**PHASE**)
  - [ ] `modules-implicit-checker` Read every `.nupp` file as a declared module named after its path
    - A file with no `module` line exports with `export` and gets grouped cycle checking.
    - The 321 files without a `module` line still check, run and pass their suites.
  - [ ] `modules-return-value` Accept `return value` as the module value
    - `export = value` reports a fix that writes `return value`.
  - [ ] `modules-global-plumbing` Remove the project-global index
    - `resolveProjectType`, `resolveProjectValue`, the header's global entries and `NUPP2102`/`NUPP2104` are gone, with their tests.
- [ ] `modules-drop-lines` Remove module lines and reserve `cdef` (**PHASE**)
  - [ ] `modules-pin` Move the stage-zero pin past `modules-implicit`
  - [ ] `modules-delete-lines` Delete every `module` line and refuse new ones
    - `nupp check` offers the deletion as a fix.
  - [ ] `cdef-reserve` Rename `ffi.cdef` to `ffi.declare` and reserve `cdef`
    - The checker reads `ffi.declare` blocks the way it read `ffi.cdef` ones, `pcall(ffi.declare, ...)` included.
