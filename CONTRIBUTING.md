# Contributing to Nupp

Build from a checkout to use the language and runtime on `main`.
The [installation guide](https://nupp.org/getting-started/installation/)
also covers packaged releases.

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
| LuaRocks | [Rock dependencies](https://nupp.org/learn/projects/build/#rock-dependencies) | Provisioned on first use on macOS and Linux. On Windows, put LuaRocks on `PATH`. |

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

On Windows, Command Prompt and programs that spawn the checkout launcher by
path can run `bin/nupp.cmd`. It uses the Git Bash executable named by
`NUPP_BASH` or finds Git Bash next to the Git installation on `PATH`.
Hosts that cancel a compiler process can launch the built `nupp.exe` directly
or end the launcher and its child processes together.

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

`tests/groups.nupp` defines the groups. A group member that names no suite is an
error rather than an empty run. It also lists the suites and cases that run on
a particular runtime, with a reason for each. The test runner reports cases
it could not execute on the current runtime.

## What CI asks of a change

Open a pull request against `main` when the local checks pass. Pushing a
task branch or opening a draft leaves the compiler matrix idle. Marking
the pull request ready starts CI.

```bash
git push -u origin my-task-branch
gh pr create --base main
gh pr merge --auto
```

The branch rules require a pull request, the merge queue and a passing
`required-ci` status. The queue tests the proposed merge with changes
ahead of it, then squashes the pull request into one commit. To update a
published branch, merge `origin/main` into it.

The [CI classifier](.github/scripts/classify-changes.lua) selects jobs
from the changed paths. The [compiler workflow](.github/workflows/compiler.yml)
reports the combined result as `required-ci`.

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

`nupp init --list` also shows the library template. See [Getting started](https://nupp.org/getting-started/) for the
project loop and what each template contains.

## See also

- [build.md](https://nupp.org/learn/projects/build/) for every manifest key,
  target kind, and cache
- [tour.md](https://nupp.org/getting-started/tour/) for the language itself,
  one construct at a time
- [tooling.md](https://nupp.org/learn/tooling/) for what the rest of the
  binary does
- [testing.md](https://nupp.org/learn/projects/testing/) for configuring a
  suite of your own
