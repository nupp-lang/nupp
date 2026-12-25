---
order: 5
redirects: learn/getting-started/installation
---

# Installation

These guides describe `main`. The packaged
[v0.0.14 release](https://github.com/nupp-lang/nupp/releases/tag/v0.0.14)
predates the current virtual machine. To follow the guides with the
current compiler, [build from source](#build-from-source).

## Build from source

To build the compiler, follow the
[contributing guide](https://github.com/nupp-lang/nupp/blob/main/CONTRIBUTING.md).
It covers the C toolchain and the compiler used for the first build.
From a checkout on macOS or Linux, put its `bin` directory first on
`PATH` so project tasks use the same compiler as the shell.

```bash
export PATH="$PWD/bin:$PATH"
nupp --version
```

## Start a project

```bash
nupp init app hello
cd hello
nupp check
nupp test
nupp task start
```

Continue with [Getting started](index.md) for the project loop and templates.

## Homebrew on macOS

Use Homebrew, Scoop or an archive for the released compiler.

The Homebrew tap supports Apple-silicon macOS:

```bash
brew install nupp-lang/tap/nupp
```

Upgrade later with:

```bash
brew update
brew upgrade nupp
```

Release CI signs and notarizes the macOS binary with a Developer ID when the
project's Apple credentials are configured, and otherwise ships it with only
the ad-hoc signature every arm64 executable carries. `SIGNING.txt` in the
archive says which. An archive without a Developer ID downloaded through a
browser may make macOS ask for explicit approval the first time it runs; use
**Open Anyway** under **System Settings > Privacy & Security** if that happens.

## Scoop on Windows

The Scoop bucket supports 64-bit Windows:

```powershell
scoop bucket add nupp https://github.com/nupp-lang/scoop-bucket
scoop install nupp
```

Upgrade later with:

```powershell
scoop update
scoop update nupp
```

## Direct downloads

The [v0.0.14 release](https://github.com/nupp-lang/nupp/releases/tag/v0.0.14)
includes these archives.

| Platform | Archive |
| --- | --- |
| Linux x86-64 | `nupp-linux-x86_64.tar.gz` |
| Apple-silicon macOS | `nupp-macos-arm64.tar.gz` |
| Windows x86-64 | `nupp-windows-x86_64.zip` |

Extract the archive, put `nupp` or `nupp.exe` on `PATH`, and verify it:

```bash
nupp --version
```

That prints one line, `nupp` and the release, which is the release you
downloaded. `nupp --help` lists what it can do.
