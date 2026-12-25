<img src="docs/public/images/og.png" alt="Nupp" width="460" align="center"/>

# Nupp

Nupp is a statically typed programming language with refinement types,
[ownership](docs/learn/runtime/ownership/index.md) and a virtual machine
that can compile hot functions as they run. Nupp also supports
[ahead-of-time compilation](docs/learn/performance/ahead-of-time/index.md),
[SIMD](docs/learn/performance/ahead-of-time/simd-programming.md) and
[GPU compute](docs/learn/performance/ahead-of-time/gpu.md).

```nupp
local type Percent = types.range(integer, 0, 100)

local function salePrice(cents: integer, discount: Percent): integer
    return cents * (100 - discount) // 100
end

print(salePrice(2500, 20))  -- 2000
```

The [range](docs/learn/language/types/constrained.md) is inclusive.
Change `20` to `101` and the compiler rejects the call.

## Start a project

For the language documented on `main`, [build from source](CONTRIBUTING.md)
and put the checkout's `bin` directory first on `PATH`. The
[packaged release](docs/getting-started/installation.md) predates this VM.

```bash
nupp init app hello
cd hello
nupp check
nupp test
nupp task start
```

Edit `hello/src/greeting.nupp` to change the greeting. The
[tour](docs/getting-started/tour.md) introduces the language and the
[guides](docs/learn/index.md) cover the standard library and tools.

## Compilation and deployment

A library ships as source. For an application, `nupp build` writes a launcher
and a matching `.core` directory. Distribute them together with the libraries
the build writes beside them. See [Distribution](docs/reference/distribution.md).

## Tooling

Run `nupp check` to find errors, `nupp fmt --write` to format source, and
`nupp explain CODE` to look up a diagnostic.

See [Tooling](docs/learn/tooling/index.md) and the
[CLI reference](docs/reference/cli.md) for command options.
