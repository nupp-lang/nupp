<img src="docs/public/images/og.png" alt="Nupp" width="460" align="center"/>

# Nupp

Nupp is a statically typed programming language with refinement types,
[ownership](docs/learn/runtime/ownership/index.md) and a virtual machine
that can compile hot functions as they run. Nupp also supports
[ahead-of-time compilation](docs/learn/performance/ahead-of-time/index.md),
[SIMD](docs/learn/performance/ahead-of-time/simd-programming.md) and
[GPU compute](docs/learn/performance/ahead-of-time/gpu.md).

## Goals

This is what Nupp is being built to do. Some of it works today and some,
such as rewind, regions and windowing, is still being built.

1. **Proofs that make code safer and faster.** You write ordinary typed code.
   What the compiler proves about it catches mistakes and removes checks at
   run time.
2. **Rewind.** Save a whole running program, including its coroutines and
   native resources, then restore it or step it back exactly. That gives
   games save states and rollback netcode, and makes bugs replayable.
3. **Control over memory without lifetimes.** Garbage collection is the
   default. `@nogc` guarantees that a hot path never uses the collector, and
   regions free memory in bulk. You never write a lifetime.
4. **One language at every speed.** The same source runs at once as a script,
   speeds up through the JIT, or compiles ahead of time to match C, with SIMD
   and GPU code included.
5. **Graphics, windowing and input built in.** Open a window, draw with the
   GPU and read the keyboard, pointer, touch and gamepads from the standard
   library, with one API on macOS, Windows, Linux and the browser.
6. **Open while it runs.** Load plugins and reload code in a live program,
   and the JIT adapts to the new code.
7. **Instant feedback.** After an edit, see the first error in 0.1 seconds
   and run the program in 0.5, even in a large project.

## Example

```nupp
local type Percent = types.range(integer, 0, 100)

local function price(cents: integer, discount: Percent): integer
    return cents * (100 - discount) // 100
end

print(price(2500, 20))  -- 2000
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
