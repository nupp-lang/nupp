-- Runtime `load` chunks through the partial evaluator: a chunk is plain Lua,
-- the body of a function of `...` whose free names are fields of its
-- environment, or a checked Nupp module compiled as a module instance
-- (`nupp.compiler.vm.corechunk`). `load` still lowers both through
-- `functiongraph` alone. Each fixture is compiled as `load` compiles it and
-- again routed (`nupp.compiler.pe.route`); the core runs both, and they
-- answer the same values but where a difference is recorded here. Those
-- differences are what keeps `corechunk` from routing.
local test = require("assert")
local corechunk = require("nupp.compiler.vm.corechunk")
local program = require("nupp.compiler.vm.programgraph")
local tagged = require("nupp.compiler.vm.taggedprofile")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local writer = require("nupp.compiler.vm.coreartifact")
local route = require("nupp.compiler.pe.route")
local M = {}

local VERSION = 8

-- Each chunk by name: its text, the arguments it is called with, and whether
-- `load` was given an environment for it. One that `falls` holds a construct
-- the core form does not have yet, so `functiongraph` builds an owner of it.
-- One that `differs` runs to other values through the evaluator, and says
-- how; `expected` is what it answers, as text.
local CHUNKS = {
    {name = "literal", text = "return 1 + 2, 'a' .. 'b', nil, true"},
    {name = "arguments", text = "local a, b = ...\nreturn a + b, select('#', ...), ...", arguments = {3, 4, 5}},
    {
        name = "globals",
        text = [[
pechunkCounter = (pechunkCounter or 0) + 1
pechunkCounter = pechunkCounter + 1
local seen = pechunkCounter
pechunkCounter = nil
return seen, type(print), tostring(pechunkMissing)
]]
    },
    {
        name = "globalFunction",
        -- A function statement naming a global, and a read of that global
        -- from another function.
        falls = true,
        text = [[
function pechunkDouble(n)
    return n * 2
end
function pechunkTable()
    return {pechunkDouble(1)}
end
local a, b = pechunkDouble(4), #pechunkTable()
pechunkDouble, pechunkTable = nil, nil
return a, b
]]
    },
    {
        name = "closures",
        text = [[
local function counter(step)
    local n = 0
    return function()
        n = n + step
        return n
    end
end
local tick = counter(2)
tick()
local function pack(...)
    return {n = select("#", ...), ...}
end
local packed = pack(1, nil, 3)
return tick(), packed.n, packed[1], packed[3]
]]
    },
    {
        name = "loops",
        text = [[
local total = 0
for i = 1, 10 do
    if i % 2 == 0 then
        goto continue
    end
    total = total + i
    ::continue::
end
local words = {}
for word in ("alpha beta gamma"):gmatch("%a+") do
    words[#words + 1] = word:upper()
end
local n = 0
while n < 5 do
    n = n + 1
end
repeat
    n = n - 2
until n < 0
local keys = {}
for k, v in pairs({a = 1}) do
    keys[#keys + 1] = k .. v
end
for i = 3, 1, -1 do
    keys[#keys + 1] = i
end
return total, table.concat(words, " "), n, table.concat(keys, ",")
]]
    },
    {
        name = "gotos",
        -- A goto other than to the label that ends its loop.
        falls = true,
        text = [[
local n = 0
do
    goto done
end
n = 100
::done::
for i = 1, 3 do
    for j = 1, 3 do
        if j == 2 then
            goto next
        end
        n = n + j
    end
    ::next::
end
return n
]]
    },
    {
        name = "errors",
        text = [[
local ok, message = pcall(function()
    error("chunk raised")
end)
local fine, value = pcall(function(...)
    return select("#", ...)
end, 1, 2)
local okTable, payload = pcall(error, {code = 7})
return ok, message, fine, value, okTable, payload.code
]]
    },
    {
        name = "methods",
        text = [[
local account = {balance = 10}
function account:deposit(n)
    self.balance = self.balance + n
    return self
end
function account.report(self)
    return ("%d"):format(self.balance)
end
local meta = setmetatable({}, {__index = function(_, key)
    return key .. "!"
end, __call = function(_, a)
    return a + 1
end})
return account:deposit(5):report(), meta.hi, meta(1), #"abc", -account.balance
]]
    },
    {
        name = "multiple",
        text = [[
local function three()
    return 1, 2, 3
end
local a, b, c, d = three()
local t = {three(), three()}
local first = (three())
local x, y = 1
x, y = y, x
return a, b, c, d, #t, first, x, y, three()
]]
    },
    {
        name = "operators",
        text = [[
local a, b = 7, 2
local nothing
return a // b, a % b, a / b, a ^ b, a & b, a | b, a ~ b, a << b, a >> b, ~a
]]
    },
    {
        name = "comparisons",
        text = [[
local a, b = 7, 2
local nothing
return a == b, a ~= b, a < b, a <= b, not a, nothing or "none", nothing and 1, a .. b, 1 < 2 and "y" or "n"
]]
    },
    {
        -- indexedassignmenttest / rootedStructFieldsEvaluateIndicesOnce and
        -- spanAssignmentsPreserveLocationsOrderAndTupleAdjustment fail the
        -- same way in module instances.
        name = "assignmentOrder",
        differs = "an assignment to several targets stores left to right, after an earlier target's index is rebound",
        text = [[
local t = {0, 0}
t[1], t[1] = 1, 2
local u = {0, 0}
local i = 1
i, u[i] = i + 1, 20
return t[1], u[1], u[2], i
]],
        expected = "boolean:true number:1 number:20 number:0 number:2"
    },
    {
        -- cichangeclassifiertest / partialEvaluatorChangesSelectTheCompilersChecks
        -- (`dofile("tests/groups.lua")`) and taskstest /
        -- runAnswersTheBodysWholeResultPack (`tasks.run`).
        name = "libraryResults",
        differs = "a call of a library function typed with one result binds one, where the call answers more",
        text = [[
local file = os.tmpname()
local out = assert(io.open(file, "w"))
out:write("return 1, 2")
out:close()
local a, b = dofile(file)
os.remove(file)
return a, b
]],
        expected = "boolean:true number:1 number:2"
    },
    {name = "fenced", text = "x = 1\ny = (y or 0) + 2\nreturn x + y, print == nil", sandboxed = true},
    {name = "empty", text = ""},
    {name = "varargTail", text = "local function f(...) return ... end\nreturn f(...)", arguments = {1, nil, 3}}
}

-- Checked Nupp fragments, each compiled as a module instance
-- (`corechunk.compileModule`): what it answers as text, and where the
-- evaluator's graph computes something else, how it `differs`. Those keep
-- module instances on `functiongraph` (`corechunk`'s `profile`); each is the
-- smallest program found for a suite that fails once they are routed, named
-- beside it.
local MODULES = {
    {
        name = "records",
        text = [[
local record Point
    x: integer
    y: integer
end
local function sum(p: Point): integer
    return p.x + p.y
end
local total: integer = 0
for i = 1, 3 do
    total += sum(Point(x = i, y = i * 2))
end
return total, #("abc" .. total)
]],
        expected = "number:18 number:5"
    },
    {
        -- vmfornumtest / integerCountersStopBeforeSignedOverflowAndKeepTheirSubtype
        name = "counterOverflow",
        differs = "a numeric for whose step carries its counter past the integers counts on in floats",
        text = [[
local values: {string} = {}
local library: any = math
for i = 9223372036854775807LL, -9223372036854775808LL, -9223372036854775808LL do
    values[#values + 1] = tostring(library.type(i)) .. ":" .. tostring(i)
    if #values > 8 then error("numeric loop did not terminate") end
end
return table.concat(values, ",")
]],
        expected = "string:integer:9223372036854775807,integer:-1"
    },
    {
        -- unsignedtexttest / aUint64WritesItsUnsignedDecimal
        name = "unsignedText",
        differs = "a uint64 joined to a string is written as the signed integer of its bits",
        text = [[
local largest: uint64 = 18446744073709551615ULL
return "v" .. largest, largest .. "!"
]],
        expected = "string:v18446744073709551615 string:18446744073709551615!"
    },
    {
        -- fixedwidthtest / unsignedIntegerDivisionAndOrderingReadTheValue,
        -- unsignedFloatArithmeticUsesMagnitudeInBothOperandPositions
        name = "unsignedArithmetic",
        differs = "uint64 division, modulo and float arithmetic read the value as signed",
        text = [[
local high: uint64 = 9223372036854775808ULL
local value: uint64 = 18446744073709551615ULL
return tostring(high // 10ULL), tostring(high % 10ULL), value + 0.0 == 18446744073709551616.0
]],
        expected = "string:922337203685477580 string:8 boolean:true"
    },
    {
        -- operatortest / compoundAssignmentEvaluatesThePrefixOnce; soatest /
        -- nanAndFractionalRowIndexesAreRefused fails the same way
        name = "compoundKey",
        differs = "a compound assignment through a called key does not derive: reused callsite identity",
        text = [[
local keys = 0
local t = {a = 1}
local function key(): string
    keys = keys + 1
    return "a"
end
t[key()] += 5
return keys, t.a
]],
        expected = "number:1 number:6"
    },
    {
        -- indexedassignmenttest / simultaneousStoresOnAWritableSpan
        name = "aliasedStores",
        differs = "two stores to one element in one assignment keep the other one's value",
        text = [[
local array = table.Array
local function apply(): number
    const storage = array.scalar(array.number, 2)
    const values = storage:write()
    values[1], values[2] = 3, 4
    values[1], values[1] = values[2], values[1]
    local result = values[1] * 10 + values[2]
    own.drop(values)
    return result
end
return apply()
]],
        expected = "number:44.0"
    }
}

-- Chunk `case`'s catalog, as `load` describes it.
local function described(case)
    local catalog, problem = corechunk.describe(case.text, case.name, "=" .. case.name, case.sandboxed == true)
    assert(catalog, problem)

    return catalog
end

-- The binary chunk of `case` lowered with `profile`.
local function bytes(case, profile)
    local compiled = program.compile(described(case), profile)

    return writer.chunk(executable.fromChecked(compiled, VERSION, true))
end

-- What running binary chunk `chunk` of `case` gives, as text.
local function ran(case, chunk)
    local env = case.sandboxed and {} or nil
    local fn = assert(load(chunk, "=" .. case.name, "b", env))
    local arguments = case.arguments or {}
    local results = table.pack(pcall(fn, arguments[1], arguments[2], arguments[3]))
    local out = {}
    for index = 1, results.n do
        out[index] = type(results[index]) .. ":" .. tostring(results[index])
    end

    return table.concat(out, " ")
end

-- The binary chunk of module fragment `case`, its body a function as a
-- fragment's is (tests/program.lua), lowered with `profile`.
local function moduleBytes(case, profile)
    local display = "pechunk-" .. case.name .. ".nupp"
    local catalog, problem = corechunk.describeModule(
        "return function(...: any): ...any " .. case.text .. "\nend\n",
        display,
        "@" .. display,
        "pechunk" .. case.name
    )
    assert(catalog, problem)

    return writer.chunk(executable.fromChecked(program.compile(catalog, profile), VERSION, true))
end

-- What module fragment `case` answers lowered with `profile`, as text.
local function moduleRan(case, profile)
    local results = table.pack(
        pcall(function()
            local body, failure = load(moduleBytes(case, profile), "@" .. case.name, "b")
            if failure ~= nil then
                error(failure, 0)
            end

            return body()
        end)
    )
    local out = {}
    for index = 2, results.n do
        out[#out + 1] = type(results[index]) .. ":" .. tostring(results[index])
    end

    return (results[1] and "" or "raised ") .. table.concat(out, " ")
end

-- Every owner of every chunk is the evaluator's, the chunk function of
-- `...` and the initializer that makes it included: none falls to
-- functiongraph but those of the chunks marked.
function M.everyChunkOwnerIsBuiltByTheEvaluator()
    local refused = {}
    for _, case in ipairs(CHUNKS) do
        if case.falls then
            goto continue
        end
        local profile = route.profile(tagged.forVersion(VERSION))
        local compiled = program.compile(described(case), profile)
        for _, owner in ipairs(compiled.catalog.owners) do
            local taken = route.taken(profile, owner)
            if taken ~= true and (owner.kind == "function" or owner.kind == "module") then
                refused[
                    #refused + 1
                ] = case.name .. " " .. tostring(
                    owner.name
                ) .. ": " .. (type(taken) == "table" and table.concat(taken, "; ") or tostring(taken))
            end
        end
        ::continue::
    end
    test.eq(#refused, 0, table.concat(refused, "\n"))
end

-- Both lowerings of each chunk run to the same values, but where a
-- difference is recorded: there `functiongraph`'s are the chunk's.
function M.routedChunksRunAsFunctiongraphsDo()
    for _, case in ipairs(CHUNKS) do
        local lowered = ran(case, bytes(case, tagged.forVersion(VERSION)))
        assert(lowered:find("^boolean:true"), case.name .. ": " .. lowered)
        if case.differs then
            test.eq(lowered, case.expected, case.name)
        else
            test.eq(ran(case, bytes(case, route.profile(tagged.forVersion(VERSION)))), lowered, case.name)
        end
    end
end

-- A module instance answers what its fragment says through `functiongraph`,
-- and the same through the evaluator but where a difference is recorded.
function M.moduleInstancesRunAsFunctiongraphsDo()
    for _, case in ipairs(MODULES) do
        test.eq(moduleRan(case, tagged.forVersion(VERSION)), case.expected, case.name)
        if not case.differs then
            test.eq(moduleRan(case, route.profile(tagged.forVersion(VERSION))), case.expected, case.name)
        end
    end
end

-- A chunk's inventory names what keeps it from compiling: nothing, for
-- these.
function M.inventoriesAreEmpty()
    for _, case in ipairs(CHUNKS) do
        local found, problem = corechunk.inventory(case.text, case.name)
        assert(found, problem)
        test.eq(#found.owners, 0, case.name .. ": " .. tostring(found.owners[1] and found.owners[1].problem))
    end
end

return M
