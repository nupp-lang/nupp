---
order: 40
redirects: learn/language/gradual-typing
---

# File types

Write new modules in `.nupp` files. Define the public types and the code
that uses them in the same file.

```nupp
export record Point
    x: number
    y: number
end

export function scale(p: Point, k: number): Point
    return Point(x = p.x * k, y = p.y * k)
end
```

## File extensions

| Extension | Holds |
| --- | --- |
| `.nupp` | Nupp source; unknown variables and untyped exports are errors |

## Unknown variables and untyped exports

In a `.nupp` file, the checker reports unknown variables and missing types
on public declarations. Here `double` needs a parameter type and a result
type, and the name `factr` has no definition.

```nupp:fragment
export function double(n)
    return n * factr
end
```

```text [nupp check models.nupp]
error: NUPP2106: an exported function must write its public result type
error: NUPP2106: an exported function must write every public parameter type
error: NUPP2105: unknown variable "factr"
```

Inside the file nothing more is asked. An unannotated local takes the type its
initializer settles and an unannotated parameter is `any`, as
[Inference](types/index.md#inference) describes.

## One file per module

A module's contract lives in the module that supplies the value. There is no
companion declaration file, and `nupp check` reports `NUPP1002` for a
`.d.nupp` file.

For a source module, write the public signature on the implementation.
A file that has `import widget` gets the type of this function directly.

```nupp [widget.nupp]
export function label(id: integer): string
    return "widget " .. tostring(id)
end
```

For a C symbol, declare the foreign signature in the module. Export just
the operations callers need. See [C interop](../runtime/c-interop/index.md)
for library selection and header imports.

```nupp [distance.nupp]
cdef function abs(value: int32): int32

export function magnitude(value: int32): int32
    return abs(value)
end
```

For a dynamic provider, validate each value before returning it across a
typed boundary. For example, an adapter can reject a missing or malformed
label when reading a dynamically supplied table.

```nupp [labels.nupp]
local function checkedlabel(value: any): string
    if type(value) ~= "string" then
        error("expected a string label")
    end
    return value
end

export function read(values: {[string]: string}, id: string): string
    return checkedlabel(values[id])
end
```

## Constructs that aren't erased

A `struct` has a checked fixed C layout, and the program keeps that layout at
run time. A C header imports as checked declarations that load native symbols.
A type assertion with `as` performs no runtime conversion.

```nupp
local struct Vec2
    x: float
    y: float
end
```

See [Structs](types/records-and-structs.md#structs) for the layout rules.
