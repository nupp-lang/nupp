local testAssert = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local program = require("program")
local envMod = require("nupp.compiler.project.env")

local HERE = require("helpers.paths").tests
local env = envMod.new(HERE .. "/..")

local function run(src)
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax errors")
    local diags = check.check(result, "test.nupp", env, check.library("tableintrinsictest"))
    testAssert.eq(#diags, 0, "check diagnostics" .. (diags[1] and (": " .. diags[1].msg) or ""))

    return program.run(result, "table_intrinsic_test", "test.nupp")
end

local M = {}

function M.tableMovePreservesOverlapAndDestinationIdentity()
    local values, same = run(
        [[
local values: {integer} = {1, 2, 3, 4}
local result = table.move(values, 1, 3, 2)
return values, result == values
]]
    )
    testAssert.eq(same, true)
    testAssert.deepeq(values, {1, 1, 2, 3})
    values, same = run(
        [[
local values: {integer} = {1, 2, 3, 4}
local result = table.move(values, 2, 4, 1, nil)
return values, result == values
]]
    )
    testAssert.eq(same, true)
    testAssert.deepeq(values, {2, 3, 4, 4})
    local source, destination, returned = run(
        [[
local source: const {integer} = {7, 8, 9}
local destination: {integer} = {1, 2, 3, 4}
local result = table.move(source, 1, 3, 2, destination)
return source, destination, result == destination
]]
    )
    testAssert.eq(returned, true)
    testAssert.deepeq(source, {7, 8, 9})
    testAssert.deepeq(destination, {1, 7, 8, 9})
end

function M.tableMoveKeepsEmptyMissingAndNonpositiveKeyRanges()
    local destination, same, unchanged = run(
        [[
local source: {integer} = {}
source[-2], source[-1], source[0] = 6, 7, 8
local destination: {integer} = {1, 2, 3}
local result = table.move(source, -2, 0, 4, destination)
local empty = table.move(source, 2, 1, 10, destination)
return destination, result == destination, empty == destination and destination[10] == nil
]]
    )
    testAssert.eq(same, true)
    testAssert.eq(unchanged, true)
    testAssert.deepeq(destination, {1, 2, 3, 6, 7, 8})
    local copied = table.move({9}, 1, 3, 1, {1, 2, 3})
    testAssert.eq(copied[1], 9)
    testAssert.eq(rawget(copied, 2), nil)
    testAssert.eq(rawget(copied, 3), nil)
    local ok, problem = pcall(table.move, {}, "not a number", 1, 1)
    testAssert.eq(ok, false)
    testAssert.matches(tostring(problem), "number expected")
end

-- base-passes: Dense moves must preserve identity and clear copied holes.
function M.tableMoveKeepsHolesDuringSelfCopyAndOverwrite()
    local same, cleared = run(
        [[
local source: {any} = {"one", "hole", "three"}
source[2] = nil
local destination: {any} = {"old", "keep or clear", "old"}
local same = table.move(source, 1, 3, 1, source) == source
table.move(source, 1, 3, 1, destination)
return same, rawget(destination, 2) == nil and destination[3] == "three"
]]
    )
    testAssert.eq(same, true)
    testAssert.eq(cleared, true)
end

function M.loadingTheTableExtensionsPreservesCoreMove()
    local standard = require("nupp.runtime.standardtable")
    local move = standard.value.move
    local reads, writes = 0, 0
    local source = setmetatable({}, {
        __index = function()
            reads = reads + 1
            return "from meta"
        end
    })
    local captured = {}
    local destination = setmetatable({}, {
        __newindex = function(_, index, value)
            writes = writes + 1
            captured[index] = value
        end
    })
    testAssert.eq(move(source, 1, 1, 3, destination), destination)
    testAssert.eq(captured[3], "from meta")
    testAssert.eq(reads, 1)
    testAssert.eq(writes, 1)
end

-- base-passes: The fast path must defer to the existing index and newindex hooks.
function M.tableMoveCallsIndexMetamethods()
    local wrote, read, written = run(
        [[
local source: {any} = {"one", "hole", "three"}
source[2] = nil
local read, written = 0, 0
setmetatable(source, {__index = function() read = read + 1 return "from meta" end})
local target: {any} = {}
local captured: {any} = {}
setmetatable(target, {__newindex = function(_, index: integer, item: any)
    written = written + 1
    captured[index] = item
end})
table.move(source, 1, 3, 1, target)
return rawget(captured, 2) as string?, read, written
]]
    )
    testAssert.eq(wrote, "from meta")
    testAssert.eq(read, 1)
    testAssert.eq(written, 3)
end

-- base-passes: Bulk moves must keep young values reachable from an older table.
function M.tableMoveKeepsReferencesAcrossCollection()
    local first, last = run(
        [[
local destination: {any} = {}
for i = 1, 384 do destination[i] = false end
collectgarbage("generational")
collectgarbage("collect")
do
    local source: {any} = {}
    for i = 1, 384 do source[i] = {label = i} end
    table.move(source, 1, 384, 1, destination)
end
for _ = 1, 6 do collectgarbage("step", 1) end
collectgarbage("collect")
return destination[1].label as integer, destination[384].label as integer
]]
    )
    testAssert.eq(first, 1)
    testAssert.eq(last, 384)
end

function M.tableMoveKeepsAdjacentInt64EndpointKeys()
    local same, first, last = run(
        [[
local first: integer = 0x7ffffffffffffffe
local last: integer = 0x7fffffffffffffff
local source: {integer} = {}
source[first], source[last] = 17, 29
local destination: {integer} = {}
local result = table.move(source, first, last, first, destination)
return result == destination, destination[first], destination[last]
]]
    )
    testAssert.eq(same, true)
    testAssert.eq(first, 17)
    testAssert.eq(last, 29)
end

function M.tableNewAndClearRun()
    local src = table.concat(
        {
            "local first = table.new(2, 0)",
            "local second = table.new(0, 2)",
            "table.clear(first)",
            "table.clear(second)",
            "return first, second",
        },
        "\n"
    )
    local first, second = run(src)
    testAssert.eq(next(first), nil, "first table was cleared")
    testAssert.eq(next(second), nil, "second table was cleared")
end

function M.tableFillUsesInclusiveRawRanges()
    local unchanged, shared, first, middle, last, wide, calls = run(
        [[
local data: {any} = {"a", "b", "c"}
local seen = 0
setmetatable(data, {
    __index = function() seen = seen + 1 return "missing" end,
    __newindex = function() seen = seen + 1 end,
    __len = function() seen = seen + 1 return 8 end,
})
rawset(data, "named", "preserved")
local item = {text = "shared"}
table.fill(data, item)
local shared = rawget(data, 1) == item and rawget(data, 2) == item and rawget(data, 3) == item
assert(select("#", table.fill(data, "outside", 5, 4)) == 0)
table.fill(data, nil, 2, 3)
table.fill(data, "tail", 7, 7)
table.fill(data, "wide", 0x7ffffffffffffffe, 0x7fffffffffffffff)
table.fill(data, nil, 0x7ffffffffffffffe, 0x7ffffffffffffffe)
return rawget(data, "named") as string, shared, rawget(data, 2) as string?, rawget(data, 5) as string?,
    rawget(data, 7) as string, rawget(data, 0x7fffffffffffffff) as string, seen
]]
    )
    testAssert.eq(unchanged, "preserved")
    testAssert.eq(shared, true)
    testAssert.eq(first, nil)
    testAssert.eq(middle, nil)
    testAssert.eq(last, "tail")
    testAssert.eq(wide, "wide")
    testAssert.eq(calls, 0)
end

function M.tableFillChecksItsBoundsAndReceiverBeforeWriting()
    local start, last, fractional, oversized, frozen, set, first, second = run(
        [[
local data: {string} = {"one", "two"}
local fill: any = table.fill
local start = pcall(fill, data, "changed", 0, 2)
local last = pcall(fill, data, "changed", 1, 0)
local fractional = pcall(fill, data, "changed", 1, 2.5)
local oversized = pcall(fill, data, "changed", 1, 0x7fffffffffffffff)
table.freeze(data)
local frozen = pcall(fill, data, "changed")
local set = pcall(fill, table.createset(1, 2), true, 1, 2)
return start, last, fractional, oversized, frozen, set, data[1], data[2]
]]
    )
    testAssert.eq(start, false)
    testAssert.eq(last, false)
    testAssert.eq(fractional, false)
    testAssert.eq(oversized, false)
    testAssert.eq(frozen, false)
    testAssert.eq(set, false)
    testAssert.eq(first, "one")
    testAssert.eq(second, "two")
end

function M.tableFillChecksGeneralIntegerIndexers()
    local value, before = run(
        [[
local data: {[integer]: string} = {}
table.fill(data, "filled", 4, 6)
return data[6], data[3]
]]
    )
    testAssert.eq(value, "filled")
    testAssert.eq(before, nil)

    local source = [[
local data: {[integer]: string} = {}
table.fill(data, 9)
local readOnly: const {string} = {"fixed"}
table.fill(readOnly, "changed")
local record Closed
    label: string
end
table.fill(Closed(label = "fixed"), "changed")
]]
    local result = parser.parse(source, "test.nupp")
    testAssert.eq(#result.errors, 0)
    local diagnostics = check.check(result, "test.nupp", env)
    testAssert.eq(#diagnostics, 3)
    testAssert.eq(diagnostics[1].code, "NUPP2006")
    testAssert.eq(diagnostics[2].code, "NUPP2006")
    testAssert.eq(diagnostics[3].code, "NUPP2006")
end

function M.tableReserveAndCapacityKeepIndependentRegions()
    local empty, sequence, hash, retained, cleared, same = run(
        [[
local entries: {[integer]: string} = {}
local capacity = table.capacity
local reserve = table.reserve
local seq, rec = capacity(entries)
local empty = seq == 0 and rec == 0
reserve(entries, 16)
seq, rec = table.capacity(entries)
local sequence = seq == 16 and rec == 0 and next(entries) == nil
table.reserve(entries, nil, 15)
seq, rec = capacity(entries)
local hash = seq == 16 and rec >= 15 and next(entries) == nil
entries[1], entries[-2] = "first", "other"
table.reserve(entries, 8, 2)
local afterSeq, afterRec = capacity(entries)
local retained = entries[1] == "first" and entries[-2] == "other"
    and afterSeq == seq and afterRec == rec
    and select("#", table.reserve(entries, 8, 2)) == 0
table.clear(entries)
local cleared = next(entries) == nil
entries[1], entries[-2] = "again", "other"
table.freeze(entries)
local frozen: const {[integer]: string} = entries
afterSeq, afterRec = table.capacity(frozen)
return empty, sequence, hash, retained, cleared,
    afterSeq == seq and afterRec == rec and entries[1] == "again"
]]
    )
    testAssert.eq(empty, true)
    testAssert.eq(sequence, true)
    testAssert.eq(hash, true)
    testAssert.eq(retained, true)
    testAssert.eq(cleared, true)
    testAssert.eq(same, true)
end

function M.tableReserveRejectsInvalidRequestsBeforeGrowth()
    local rejected, untouched = run(
        [[
local entries: {[integer]: string} = {}
table.reserve(entries, 8, 2)
entries[1] = "kept"
local reserve: any = table.reserve
local capacity: any = table.capacity
local negative = pcall(reserve, entries, 16, -1)
local fraction = pcall(reserve, entries, 16, 2.5)
local huge = pcall(reserve, entries, 16, 0x7fffffffffffffff)
local seq, rec = table.capacity(entries)
table.freeze(entries)
local frozen = pcall(reserve, entries, 16, 2)
local set = pcall(capacity, table.createset(1, 2))
return not (negative or fraction or huge or frozen or set),
    seq == 8 and rec == 2 and entries[1] == "kept"
]]
    )
    testAssert.eq(rejected, true)
    testAssert.eq(untouched, true)
end

function M.tableReserveKeepsYoungReferencesInRehashedTables()
    local retained, unchanged = run(
        [[
local entries: {[integer]: any} = {}
table.reserve(entries, 0, 256)
entries[-1] = "old"
collectgarbage("generational")
collectgarbage("collect")
local function store()
    entries[-287] = {label = "young"}
    table.reserve(entries, 32, 1024)
end
store()
for _ = 1, 6 do collectgarbage("step", 1) end
collectgarbage("collect")
return entries[-287].label as string, entries[-1] == "old" and rawget(entries, 1) == nil
]]
    )
    testAssert.eq(retained, "young")
    testAssert.eq(unchanged, true)
end

function M.leavesAShadowedTableAlone()
    local src = table.concat(
        {
            "local table = {",
            "   new = function() return 7 end,",
            "   clear = function() return 8 end,",
            "   clone = function() return 9 end,",
            "}",
            "return table.new() as integer, table.clear() as integer, table.clone() as integer",
        },
        "\n"
    )
    local first, second, third = run(src)
    testAssert.eq(first, 7, "shadowed new result")
    testAssert.eq(second, 8, "shadowed clear result")
    testAssert.eq(third, 9, "shadowed clone result")
end

function M.sourceNamesLikeTheIntrinsicsSurvive()
    local src = table.concat(
        {
            "local __nuppNew = \"new\"",
            "local __nuppClear = \"clear\"",
            "local __nuppClone = \"clone\"",
            "local value = table.new(0, 1)",
            "value.key = true",
            "local copy = table.clone(value)",
            "table.clear(value)",
            "return __nuppNew, __nuppClear, __nuppClone, next(value), copy.key",
        },
        "\n"
    )
    local first, second, third, remaining, copied = run(src)
    testAssert.eq(first, "new", "source new name survives")
    testAssert.eq(second, "clear", "source clear name survives")
    testAssert.eq(third, "clone", "source clone name survives")
    testAssert.eq(remaining, nil, "table.clear still clears")
    testAssert.eq(copied, true, "table.clone still copies")
end

function M.clonesOneLevelDeep()
    local src = table.concat(
        {
            "local inner = {1, 2}",
            "local source = {kind = \"point\", inner = inner}",
            "local copy = table.clone(source)",
            "copy.kind = \"moved\"",
            "local other = table.clone({b = 2})",
            "return source, copy, other.b",
        },
        "\n"
    )
    local source, copy, other = run(src)
    testAssert.eq(other, 2, "every clone call runs")
    testAssert.eq(source.kind, "point", "the original keeps its own keys")
    testAssert.eq(copy.kind, "moved", "the copy takes its own keys")
    assert(rawequal(source.inner, copy.inner), "a nested table stays shared")
end

function M.cloneCarriesTheMetatableAcross()
    local src = table.concat(
        {
            "local base = setmetatable({}, {__index = function() return \"from base\" end})",
            "local copy = table.clone(base)",
            "return copy.absent as string, getmetatable(copy) == getmetatable(base)",
        },
        "\n"
    )
    local absent, shared = run(src)
    testAssert.eq(absent, "from base", "__index still answers for the copy")
    testAssert.eq(shared, true, "the copy shares the metatable it was cloned from")
end

-- base-passes: The unchanged clone path must retain weak-value semantics.
function M.cloneLetsWeakValuesBeCollected()
    local held, collected = run(
        [[
local function make(): ({any}, boolean)
    local value = {label = "weak"}
    local source: {any} = {value}
    setmetatable(source, {__mode = "v"})
    local copy = table.clone(source)
    return copy, copy[1] == value
end
local copy, shared = make()
collectgarbage("collect")
return shared, rawget(copy, 1) == nil
]]
    )
    testAssert.eq(held, true)
    testAssert.eq(collected, true)
end

return M
