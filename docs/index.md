---
order: 0
layout: home
---

<!-- nupp:hero -->

# Nupp

A statically typed language with refinement types and its own virtual machine.

Nupp checks value ranges and resource lifetimes at compile time. Its VM can
compile hot functions as they run. For numeric work, Nupp supports
ahead-of-time compilation, SIMD and GPU kernels.

[Get started](getting-started/index.md)

![A nuppeppo in a moonlit forest](images/nupp.png)

<!-- /nupp:hero -->

---

<!-- nupp:features -->

## Value ranges

A discount belongs between 0 and 100. Put that range in the parameter type
and the compiler rejects `salePrice(2500, 101)` at the call site.

```nupp
local type Percent = types.range(integer, 0, 100)

local function salePrice(
    cents: integer,
    discount: Percent
): integer
    return cents * (100 - discount) // 100
end

print(salePrice(2500, 20))  -- 2000
```

See [constrained types](learn/language/types/constrained.md) and
[refinements](learn/language/types/refinements.md).

## Resource lifetimes

`readText` owns the file it opens. Leaving the function closes the file,
even if the read raises an error.

```nupp
local function readText(path: string): string
    local file = assert(io.open(path, "r"))
    return file:read("*a")
end
```

See [ownership](learn/runtime/ownership/index.md) and
[borrowing](learn/runtime/ownership/borrowing.md).

## Concurrent tasks

Both timers can run while the caller waits. Each task belongs to the scope,
which waits for its children before it closes. For CPU work, `scope:work`
runs a job on a separate worker thread.

```nupp
local function wait(ms: number): number
    coroutine.sleep(ms)
    return ms
end

local scope = coroutine.scope()
local first = scope:spawn(20, wait)
local second = scope:spawn(10, wait)
print(first:await(), second:await())  -- 20  10
```

See [task scopes](learn/runtime/concurrency/task-scopes.md) and
[workers](learn/runtime/concurrency/workers.md).

## Numeric kernels

`@aot` checks that a function uses operations available to the
ahead-of-time compiler. This loop doubles each element of a writable span.

```nupp
local span = bytes.span

@aot
local function double(
    exclusive values: span.WriteSpan<float>
): nil
    for index = 1, #values do
        values[index] = values[index] * 2.0
    end
end
```

See [ahead-of-time compilation](learn/performance/ahead-of-time/index.md),
[SIMD](learn/performance/ahead-of-time/simd-programming.md) and
[GPU compute](learn/performance/ahead-of-time/gpu.md).

<!-- /nupp:features -->

::: columns

## Start here

- [Getting started](getting-started/index.md)
- [Tour of Nupp](getting-started/tour.md)
- [Installation](getting-started/installation.md)

## Learn

- [Language syntax](learn/language/syntax.md)
- [Type system](learn/language/types/index.md)
- [Ownership](learn/runtime/ownership/index.md)
- [Concurrency](learn/runtime/concurrency/suspension.md)
- [Performance](learn/performance/index.md)
- [Project builds](learn/projects/build.md)
- [Tooling](learn/tooling/index.md)

## Reference

- [CLI](reference/cli.md)
- [Annotations](api.md#annotations)
- [Derives](reference/derives.md)
- [Diagnostics](reference/diagnostics.md)
- [Lints](reference/lints.md)
- [Grammar](reference/grammar.md)
- [Distribution](reference/distribution.md)

:::
