local types = require("nupp.compiler.types")
local modules = require("nupp.tools.build.modules")

local M = {}

-- base-passes: existing primitive aliases and interned constructors share one arena.
function M.exportedConstructorsShareTheBuiltinTypes()
    assert(types.integer == types.int64 and types.integer == types.builtins.integer)
    assert(types.float == types.float64 and types.float == types.builtins.float)
    assert(types.string == types.builtins.string)
    local array = types.array(types.string)
    assert(array == types.array(types.builtins.string))
    local pack = types.pack({array, types.integer})
    assert(types.packAt(pack, 1) == array)
    assert(types.packAt(pack, 2) == types.int64)
    assert(types.pack({types.array(types.string), types.int64}) == pack)
end

-- Annotation constants retain the declared union's domain while their value keeps
-- its own primitive kind. A diagnostic must render that mismatch rather than crash
-- while trying to count a boolean as string bytes.
function M.stringDomainConstantsRenderNonStringValues()
    local term = types.constLiteral("string", false)
    assert(types.tostringConst(term) == "false")
end

-- Two binders that shadow each other are two types with one name. The module
-- fingerprint decides whether a dependent rebuilds, so rendering both by name is
-- how an interface that changed compares unchanged and nothing downstream is told.
function M.shadowedBindersDoNotCollide()
    local outer = types.typevar("T", "m.nupp:10:generic")
    local inner = types.typevar("T", "m.nupp:40:generic")
    assert(outer ~= inner, "distinct binders should intern distinctly")
    local returnsOuter = types.func({outer, inner}, {outer})
    local returnsInner = types.func({outer, inner}, {inner})
    assert(returnsOuter ~= returnsInner, "the two signatures should be two types")
    local a = modules.typeFingerprint(returnsOuter)
    local b = modules.typeFingerprint(returnsInner)
    assert(a ~= b, "two signatures fingerprinted alike: " .. tostring(a))
end

-- The mirror. A binder's name is not its identity, so renaming one leaves every
-- dependent's compiled boundary exactly as it was. The two binders here carry
-- distinct identities because interning keys on identity and would otherwise hand
-- back the first type again, comparing it with itself.
function M.renamingABinderIsNotAChange()
    local named = types.func({types.typevar("T", "before:10:generic")}, {types.typevar("T", "before:10:generic")})
    local renamed = types.func({types.typevar("Element", "after:10:generic")}, {
        types.typevar("Element", "after:10:generic")
    })
    assert(named ~= renamed, "the two signatures should be two types")
    assert(
        modules.typeFingerprint(named) == modules.typeFingerprint(renamed),
        "renaming a binder read as a changed interface: " .. modules.typeFingerprint(
            named
        ) .. " vs " .. modules.typeFingerprint(renamed)
    )
end

-- A binder is one type wherever it appears, so a signature using one twice numbers
-- it once and a signature using two numbers both.
function M.bindersNumberByFirstEncounter()
    local first = types.typevar("T", "m.nupp:10:generic")
    local second = types.typevar("U", "m.nupp:20:generic")
    local one = modules.typeFingerprint(types.func({first, first}, {first}))
    local two = modules.typeFingerprint(types.func({first, second}, {second}))
    assert(one:find("typevar#1", 1, true), "no binder numbered: " .. one)
    assert(not one:find("typevar#2", 1, true), "one binder numbered twice: " .. one)
    assert(two:find("typevar#2", 1, true), "second binder unnumbered: " .. two)
end

-- A projection is a boundary too, and it inherits the head's identity. Two of them
-- off binders that share a name have to compare unequal for the same reason the
-- binders do.
function M.projectionsOffDistinctBindersDoNotCollide()
    local first = types.typevar("T", "m.nupp:10:generic")
    local second = types.typevar("T", "m.nupp:40:generic")
    local a = types.func({first, second}, {types.projection(first, "Item")})
    local b = types.func({first, second}, {types.projection(second, "Item")})
    assert(a ~= b, "the two signatures should be two types")
    assert(
        modules.typeFingerprint(a) ~= modules.typeFingerprint(b),
        "two projections fingerprinted alike: " .. modules.typeFingerprint(a)
    )
end

function M.constBindersRenameCanonicallyAndValuesStayDistinct()
    local rows = types.constvar("Rows", "integer", "before:10:const")
    local renamed = types.constvar("Height", "integer", "after:10:const")
    local four = types.constLiteral("integer", 4)
    local first = types.carray(types.float, nil, types.constOp("*", {rows, four}))
    local second = types.carray(types.float, nil, types.constOp("*", {renamed, four}))
    assert(
        modules.typeFingerprint(first) == modules.typeFingerprint(second),
        "renaming a const binder changed its interface fingerprint"
    )

    local sixteen = types.carray(types.float, 16)
    local thirtyTwo = types.carray(types.float, 32)
    assert(
        modules.typeFingerprint(sixteen) ~= modules.typeFingerprint(thirtyTwo),
        "different const values fingerprinted alike"
    )
end

return M
