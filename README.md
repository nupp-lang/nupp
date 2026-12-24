<img src="docs/public/images/og.png" alt="Nupp" width="460" align="center"/>

# Nupp

Nupp is a statically typed Lua dialect with its own virtual machine.
Use `.nupp` for checked code and import plain `.lua` modules from the same
project.

```nupp
local record Point
    x: number
    y: number
end

local function scale(point: Point, factor: number): Point
    return Point(x = point.x * factor, y = point.y * factor)
end

print(scale(Point(x = 3, y = 4), 2).x)
```

## Install

This README describes `main`. To use the current VM, follow the
[source build instructions](CONTRIBUTING.md) and put the checkout's `bin`
directory first on `PATH`. The packaged release
[v0.0.14](https://github.com/nupp-lang/nupp/releases/tag/v0.0.14) predates
the switch.

For the released compiler on Apple-silicon macOS:

```bash
brew install nupp-lang/tap/nupp
```

On 64-bit Windows:

```powershell
scoop bucket add nupp https://github.com/nupp-lang/scoop-bucket
scoop install nupp
```

Linux archives and manual installation options are in the
[installation guide](docs/getting-started/installation.md).

## Start a project

The built-in application template includes a manifest, a checked module, a
test, and the tasks that run them:

```bash
nupp init app hello
cd hello
nupp check
nupp test
nupp task start
```

See [Getting started](docs/getting-started/index.md) for the daily loop
and the library template. Building Nupp itself from a
source checkout is documented separately in
[Contributing to Nupp](CONTRIBUTING.md).

## Language and runtime

- Checked `.nupp` source and plain `.lua` files share one module resolver.
- Records, structs, interfaces, unions, refinements, generics, and narrowing
  let the checker catch mismatched calls and missing fields.
- Affine ownership, borrowing, pinning, and lexical scopes track cleanup and C
  pointer lifetimes.
- Suspension, task scopes, and worker pools express waiting and parallel work
  without changing a function's return type.
- Comptime evaluation, type computation, reflection, and derives produce
  checked data and declarations during compilation.
- The standard library covers files, networking, TLS, HTTP, processes, data
  formats, hashes, parsing, memory views, GPU storage, and model assets.

The [guides](docs/learn/index.md) cover each area. The complete checking model
is under [Types](docs/learn/language/types/index.md).

## Compilation and deployment

A library ships as source. For an application, `nupp build` writes a launcher
and a matching `.core` directory. Distribute them together with the libraries
the build writes beside them. See [Distribution](docs/reference/distribution.md).

## Tooling

Run `nupp check` to find errors, `nupp fmt --write` to format source, and
`nupp explain CODE` to look up a diagnostic.

See [Tooling](docs/learn/tooling/index.md) for the guided command map and the
[CLI reference](docs/reference/cli.md) for exact options.
