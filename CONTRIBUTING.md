# Contributing to Nupp

Build Nupp from a source checkout when you want to change the compiler,
runtime, tooling, or documentation. To install a released binary for ordinary
project work, use the
[installation guide](https://nupp.dev/getting-started/installation/).

## Clone and build

The compiler is written in Nupp. The first command in a checkout verifies a
native compiler seed for your host, then uses it to build the compiler and
translate the runtime to C.

```bash
git clone https://github.com/nupp-lang/nupp
cd nupp
./bin/nupp version
```

## Requirements

**A C and a C++ compiler**, either `clang` with `clang++` or `gcc` with `g++`,
plus the shell, `tar` and a downloader. `NUPP_CC` and `NUPP_CXX` name them; with
neither set, Unix probes `clang`, `cc` and `gcc` in that order. Windows probes
the MinGW `gcc` pair first because the provisioned dependencies use GNU make;
the corresponding C++ names are probed beside each C compiler.

**CMake**, and a POSIX `perl` and `make`, which build the pinned C libraries
(zlib, OpenSSL, libcurl, libuv, ISA-L, cmark-gfm, libyaml, SQLite) from their
archives. On macOS, Xcode's command line tools provide everything but CMake.

**Linux** needs `pkg-config` and the ICU development package.

**Windows x64** needs the x64 Visual Studio developer environment, Clang,
NASM, and native Perl with `Locale::Maketext::Simple`. **Windows ARM64** uses
MSYS2's clangarm64 toolchain. Linux x64 also needs NASM.

The checkout builds its compiler and runtime without a Rust toolchain.
See [Building without Rust](#building-without-rust) for the audit.

### LuaJIT

Nothing Nupp builds runs on LuaJIT. The pinned LuaJIT is the interpreter
LuaRocks runs on, for projects with [rock
dependencies](https://nupp.dev/learn/projects/build/#rock-dependencies).
`scripts/toolchain` fetches LuaJIT and LuaRocks by pinned revision, refuses any
archive whose SHA-256 is not the one written down, builds each with the compiler
pair, and caches the result beside the repository so every worktree shares one
build. Outside Windows, `bin/nupp` provisions it the first time a build installs
a rock; on Windows, LuaRocks is found on `PATH`.

### JSON

The JSON decoder is written in Nupp. The simdjson binding under
`bench/serde-spike/simdjson-native` is used in performance comparisons.

### Offline and mirrored builds

Three settings, shared by everything `scripts/toolchain` fetches:

| Setting | Effect |
| --- | --- |
| `NUPP_HOST_SOURCE_DIR` | a directory of already-downloaded pinned archives |
| `NUPP_HOST_SOURCE_BASE_URL` | a flat mirror to fetch archives from |
| `NUPP_HOST_OFFLINE` | refuse to reach the network |

A digest is checked whichever of these supplied the bytes, so a mirror that
served something else is refused rather than compiled. A pin may also name
mirrors of its own (`NAME_MIRRORS`), tried in order when the origin cannot be
reached, and held to the same digest. `NUPP_TOOLCHAIN_DIR` moves where the
built components land.

### Optional components

| Component | Needed for | Installed by |
| --- | --- | --- |
| LuaRocks | projects that declare rock dependencies | `bin/nupp`, through `scripts/toolchain luarocks`, on first use |

`nupp doc` uses the native compiler's Markdown renderer and Nupp's lexer.
See [Compiler package](#compiler-package) for how to build a distribution.

## Building from a checkout

`bin/nupp` runs the compiler installed under `.nupp/core-cli`. When a compiler
input changes, the launcher builds a new generation and reuses the pieces
whose inputs still match.

```bash
./bin/nupp check
```

If a rebuild fails, the previous generation stays selected and the launcher
reports `.nupp/core-cli/build.log`. Run `sh scripts/core-cli build` to rebuild
explicitly. `scripts/core-smoke` times everyday compiler commands.

### Building without Rust

`scripts/test-no-rust` checks a clean bootstrap on a host with a native seed pin.
It clones this checkout's HEAD into a scratch
directory, so every Nupp, compiler, toolchain and C-library cache starts
empty, and runs each command there with a scratch `HOME`, nothing of the
caller's environment, and a `PATH` of only the system's tools, CMake and the
checkout's `bin`. In front of those sit shims for `cargo`, `rustc`, `rustup`,
`rustdoc`, `cargo-c`, `rust-gdb`, `sccache` and the rest, which record any
call and fail it, and for `curl`, `wget` and `git`, which record every URL.
Rust installed on the machine is left where it is and never reached.

```bash
./scripts/test-no-rust --work /some/empty/directory --keep
```

The lane then runs, once cold and once warm:

- setup: `nupp version`, which fetches the pinned core seed, verifies it
  against its digest, builds the C libraries from their pinned archives and
  builds the core compiler with the seed;
- `nupp check` of a new application, of a program that reaches zlib, ISA-L,
  SQLite, libyaml and the file system, and of a compiler module;
- `nupp build` of both, which links each against the core's C bridge and
  packages it, and each program run through `nupp run` and through its package;
- the application's own `nupp test`, and the repository suites `--suites`
  names (by default the lane's own, the builtin package and closure suites and
  the C library paths);
- each package's libraries load nothing from the build machine, and each
  package runs copied elsewhere, with the checkout's build outputs and every
  cache moved aside and the network denied.

A Rust crate sits beside the programs, under a Cargo workspace that names it,
as a user's Tecs checkout or third-party crate would: the lane proves Nupp
neither builds nor changes it. The audit at the end fails the lane if any Rust
tool was called, any URL was fetched that `scripts/toolchain.pins` does not
name, `HOME` gained Cargo or rustup state, or the warm pass fetched or rebuilt
anything. `receipt.txt` in the work directory records the source, seed,
compiler, C library and toolchain identities and each step's time. A cold run
takes about two hours on an M-series Mac, an hour and a half of it the
compiler's first build: the seed builds a first stage and that stage builds the
compiler installed, so everything it carries is lowered by these sources.
`--cold-only` skips the warm pass. `tests/norusttoolchaintest.nupp` holds the
shims and the audit to their contract in the ordinary suite, and CI runs the
lane nightly and for a change to what a bootstrap runs through when a push asks
for macOS (`[ci macos]`).

### Shared toolchain cache

Downloaded archives and toolchain components are cached beside the repository's
common Git directory for reuse by other worktrees. `NUPP_TOOLCHAIN_DIR` moves
that cache.

```bash
export NUPP_TOOLCHAIN_DIR=/var/cache/nupp/toolchain
```

The cache is keyed by the compiler pair's own version output, so switching
`NUPP_CC` from Clang to GCC builds beside the previous answer rather than over
it. `scripts/worktree BRANCH PATH [START_POINT]` seeds a new worktree with
content-validated compiler caches and the test runner's last suite timings;
generated outputs remain local to each worktree.

A binary target packages the compiler's runtime with its own program bundle.
Building each project reuses the runtime that the compiler already built.

### Build locking

Only one compiler rebuild runs in a checkout at a time, under a lock directory
holding the builder's pid. A command that finds it held waits, and then runs
what that build installed.

### Stage-zero compiler

`scripts/toolchain stage0-seed` fetches the compiler and runtime pair named by
the host's `STAGE0_CORE_URL_*` and `STAGE0_CORE_SHA256_*` pins in
`scripts/toolchain.pins`. Each worktree can use the cached archive. To build
without network access, supply the pinned archive in `NUPP_HOST_SOURCE_DIR`.

The compiler sources can use language features that the pinned compiler
already understands. `nupp fixpoint --runtime core --package-seed DIR` verifies
that the compiler rebuilds itself, assembles the seed archive, and verifies a
cold bootstrap from that archive.

## Putting `nupp` on PATH

Put the checkout's `bin` directory on your path, or put a compiler package on
your path.

## Compiler package

```bash
./bin/nupp build --target dist
```

The command writes `build/dist/nupp` (or `nupp.exe` on Windows) and its `.core`
directory. Keep the launcher, its `.core` directory, and any DLLs beside it
together when moving the package. They carry the compiler, runtime, and the
runtime sources the compiler uses to build programs.

## Running checks

```bash
./bin/nupp check
./bin/nupp test
```

`check` type-checks the project configured in `nupp.lua`. `test` runs the
configured test suites on the native core.

Run the suites that cover what changed rather than all of them. Named groups
say what a set of suites is for, and are what the workflows ask for:

```bash
./bin/nupp test --list-groups
./bin/nupp test --group=docs
./bin/nupp test --lane=shared          # the ~100 suites that use Nupp workers
./bin/nupp test --lane=shell           # suites that use reusable process workers
./bin/nupp test --exclude-group=docs   # everything an earlier run did not cover
./bin/nupp test --list-suites          # what a selection would run, running none
```

`tests/groups.lua` defines the groups. A group member that names no suite is an
error rather than an empty run. It also lists the suites and cases that run on
a particular runtime, with a reason for each. The test runner reports cases
it could not execute on the current runtime.

## What CI asks of a change

`required-ci` is the one status the trunk requires. It waits on every job in
`.github/workflows/compiler.yml` and passes only when each job the change
selected succeeded; a job that was not selected is skipped, and a job that was
selected and did not answer -- failed, or cancelled -- fails it. Its meaning
does not change when the jobs beneath it are renamed or reorganized.

The trunk ruleset requires that status and **nothing else**: no pull request, no
review, no merge queue. The worktree flow is unchanged except that the branch
goes up before the trunk does, so the commit has somewhere to be tested:

```bash
git push origin my-task-branch          # CI runs on this exact commit
# ... wait for required-ci ...
git push origin my-task-branch:main     # same SHA, already green
```

The second push is admitted because that commit already has a passing
`required-ci`. A commit nothing has tested is refused. That is the only
behaviour change, and it is the whole guarantee: what reaches `main` is a
revision that passed, not a revision near one that passed.

`--no-verify` skips the local formatting hook; nothing skips this. If the gate
ever wedges -- a workflow that cannot report `required-ci` at all -- set the
ruleset's `enforcement` to `disabled`, fix it, and set it back. Rulesets stay
editable by a repository admin whatever their bypass list says.

What a change selects is decided by `.github/scripts/classify-changes.lua` from
the paths it touches. It is deliberately conservative: a path no rule
classifies selects every job, and so does any change to `nupp.lua`,
`scripts/` or `.github/`.
`tests/tools/repository/cichangeclassifiertest.lua` asserts what representative files select, and
`.github/ci-coverage.json` records what each job and step covers -- the two are
held to the workflow itself on every run, before anything is provisioned.

Measurements live in `.github/workflows/measurements.yml`, not in the gate. A
benchmark harness that does not compile is a bug and fails there; a slower
number is not an answer about an unrelated change.

The nightly schedule runs the whole matrix whatever changed, as a backstop
against a gap in the classification. A failure there is a bug like any other.

## Your first project

The maintained application template creates the manifest, source tree, test,
and project tasks:

```bash
nupp init app hello
cd hello
nupp check
nupp test
nupp task start
```

`nupp init --list` also shows the library template. See [Getting started](https://nupp.dev/getting-started/) for the
project loop and what each template contains.

## See also

- [build.md](https://nupp.dev/learn/projects/build/) for every manifest key,
  target kind, and cache
- [tour.md](https://nupp.dev/getting-started/tour/) for the language itself,
  one construct at a time
- [tooling.md](https://nupp.dev/learn/tooling/) for what the rest of the
  binary does
- [testing.md](https://nupp.dev/learn/projects/testing/) for configuring a
  suite of your own
