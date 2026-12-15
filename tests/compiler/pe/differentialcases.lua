-- The cases the differential (pecappeddifferentialtest) and the tests that
-- own them read, so a case is never in one and not the other.
--
-- `pechunktest`'s runtime `load` chunks and module instances, each compiled
-- through `functiongraph` alone and again routed (`nupp.compiler.pe.route`),
-- with what running each gives; and `pegraphstagetest`'s generated programs:
-- the seed, how many, and the option sets each is compiled under.
local corechunk = require("nupp.compiler.vm.corechunk")
local program = require("nupp.compiler.vm.programgraph")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local writer = require("nupp.compiler.vm.coreartifact")
local route = require("nupp.compiler.pe.route")
local M = {}

local VERSION = 8

-- Each chunk by name: its text, the arguments it is called with, and whether
-- `load` was given an environment for it. One that `falls` holds a construct
-- the core form does not have yet, so `functiongraph` builds an owner of it.
-- `expected`, where given, is what it answers, as text.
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
    {
        -- bufferapitest / leaseReadsCommitOrDropExactlyOnce: a function of
        -- open results returns every result of a method of a checked
        -- receiver, though the method's type is not one function's.
        name = "forwardedMethod",
        text = [[
local reader = require("io").Reader.of("abc")
reader.readspan = function()
    return nil, "unavailable"
end
local buffer = require("bytes").Buffer.create("head")
local lease = buffer:reserve(4)
local function read()
    return reader:readinto(lease)
end
local count, reason = read()
reader:close()
buffer:close()
return count, reason
]],
        expected = "boolean:true nil:nil string:unavailable"
    },
    {name = "fenced", text = "x = 1\ny = (y or 0) + 2\nreturn x + y, print == nil", sandboxed = true},
    {name = "empty", text = ""},
    {name = "varargTail", text = "local function f(...) return ... end\nreturn f(...)", arguments = {1, nil, 3}}
}

-- Checked Nupp fragments, each compiled as a module instance
-- (`corechunk.compileModule`), with what it answers as text. Several are the
-- smallest program found for a suite that fails or failed with module
-- instances routed, named beside it; a `prelude` holds what a fragment
-- declares outside its body. `falls`, where given, lists why the evaluator
-- refuses owners of the fragment, each a pattern a refusal matches; every
-- owner none of them refuses is the evaluator's.
local MODULES = {
    {
        name = "records",
        prelude = [[
local record Point
    x: integer
    y: integer
end
]],
        text = [[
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
        -- A record a function declares, which the core form does not have:
        -- `functiongraph` builds that function.
        name = "localRecord",
        falls = {"core form: unsupported statement recordDecl"},
        text = [[
local record Point
    x: integer
end
return Point(x = 2).x
]],
        expected = "number:2"
    },
    {
        -- vmfornumtest / integerCountersStopBeforeSignedOverflowAndKeepTheirSubtype
        name = "counterOverflow",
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
    },
    {
        -- soatest / nanAndFractionalRowIndexesAreRefused: the view a row is
        -- read from is evaluated once, though the read names it within its
        -- object. `ffi.typeof<T>()` is a call of the struct provider, which
        -- never reads `ffi`.
        name = "columnarRow",
        prelude = [[
local struct Particle
    x: float32
    y: float32
end
]],
        text = [[
local particles = table.Array.alloc(ffi.typeof<Particle>(), 4, "columnar")
do
    local rows = particles:write()
    rows[2].x = 7
    rows[2].x += 1
    own.drop(rows)
end
return particles:read():slice(2, 3)[1].x
]],
        expected = "number:8.0"
    },
    {
        -- nativenumbermodeltest / floatContextsProduceFloatConstants
        name = "floatLiteral",
        text = [[
local x: float = 1
local y: float64 = 2
local z: number = 3
return math.type(x), math.type(y), math.type(x + y), math.type(z)
]],
        expected = "string:float string:float string:float string:integer"
    },
    {
        -- ownershiptest / attemptAllRunsEveryStepAfterAFailure
        -- A `drop` does not raise what its release landed: the next
        -- operation that may raise does, or the scope's end.
        name = "attemptAll",
        prelude = [[
local record Resource id: integer end
]],
        text = [[
local calls = ''
local function stop(value: Resource): nil
    calls = calls .. 'stop'
    error('stop failed')
end
local function release(value: Resource): nil
    calls = calls .. ',release'
end
local function finish(takes value: Resource): nil
    own.attemptall(value, stop, release)
end
local function open(): affine(Resource, finish)
    return Resource(id = 1)
end
local after = false
local ok = pcall(function()
    local value = open()
    own.drop(value)
    after = true
end)
return calls, ok, after
]],
        expected = "string:stop,release boolean:false boolean:true"
    },
    {
        -- ownershiptest / cancellingAQueuedTaskDropsItsTransferredCaptures
        name = "cancelledCapture",
        prelude = [[
local drops = 0
local record Resource is own.Closeable
    function close(takes self): nil drops = drops + 1 end
end
]],
        text = [[
do local scope = coroutine.scope() ;
    local resource = Resource()
    local child = scope:spawn(function(): nil takes (resource)
        resource:close()
    end)
    child:cancel()
end
return drops
]],
        expected = "number:1"
    },
    {
        -- A function of known arguments is not run as the module is built
        -- where it computes on unsigned words.
        name = "unsignedCall",
        text = [[
local function half(v: uint64): uint64
    return v // 2ULL
end
local function most(): uint64
    return 18446744073709551615ULL // 3ULL
end
local big: uint64 = 18446744073709551615ULL
return tostring(half(big)), tostring(most()), big > 1ULL, tostring(-big), tostring(~big)
]],
        expected = "string:9223372036854775807 string:6148914691236517205 boolean:true string:1 string:0"
    },
    {
        -- A signed literal past the int64 range is its 64-bit word.
        name = "wideLiteral",
        text = [[
local low = -9223372036854775808LL
return math.type(low), low == math.mininteger, 18446744073709551615LL
]],
        expected = "string:integer boolean:true number:-1"
    },
    {
        -- A variable a later target assigns is read for an earlier
        -- target's key before either is written.
        name = "heldKeys",
        text = [[
local t = {0, 0, 0}
local i: integer = 1
t[i], i = 7, 3
local u = {0, 0, 0}
local j: integer = 1
j, u[j] = 2, 9
return t[1], t[3], i, u[1], u[2], j
]],
        expected = "number:7 number:0 number:3 number:9 number:0 number:2"
    },
    {
        -- A variable a place reads is read where the place stands, though a
        -- call in a value, in a later place or in the place's own key
        -- assigns it before the write.
        name = "heldPlaces",
        text = [[
local t = {0, 0, 0}
local i: integer = 1
local function bump(): integer
    i = i + 1
    return 7
end
t[i], t[3] = bump(), 5
local a = {0, 0}
local b = {0, 0}
local o = a
local function swap(): integer
    o = o == a and b or a
    return 1
end
o[1], a[2] = swap() + 8, 4
local u = {0, 0, 0}
u[i], u[bump() - 6] = 6, 2
o[swap()] += 3
return t[1], t[2], t[3], a[1], a[2], b[1], u[1], u[2], u[3], i
]],
        expected = "number:7 number:0 number:5 number:9 number:4 number:3 number:2 number:6 number:0 number:3"
    },
    {
        -- A store to a field of a columnar view's row evaluates the view and
        -- the row's index once, a compound one for its read and its write.
        name = "columnarStore",
        prelude = [[
local struct Particle
    x: float32
    y: float32
end
]],
        text = [[
local particles = table.Array.alloc(ffi.typeof<Particle>(), 4, "columnar")
local calls: integer = 0
local function idx(): integer
    calls = calls + 1
    return calls
end
do
    local rows = particles:write()
    rows[idx()].x = 7
    rows[idx()].x += 1
    rows[idx()].y, rows[1].y = 5, rows[1].x
    own.drop(rows)
end
local view = particles:read()
return view[1].x, view[2].x, view[3].y, view[1].y, calls
]],
        expected = "number:7.0 number:1.0 number:5.0 number:7.0 number:3"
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
-- fragment's is (tests/program.lua), lowered with `profile`. Where
-- `profile` routes, `fell` takes each owner of the fragment's module the
-- evaluator did not build, as its name and why.
local function moduleBytes(case, profile, fell)
    local display = "pechunk-" .. case.name .. ".nupp"
    local name = "pechunk" .. case.name
    local catalog, problem = corechunk.describeModule(
        (case.prelude or "") .. "return function(...: any): ...any " .. case.text .. "\nend\n",
        display,
        "@" .. display,
        name
    )
    assert(catalog, problem)
    local compiled = program.compile(catalog, profile)
    for _, owner in ipairs(fell and compiled.catalog.owners or {}) do
        local taken = owner.scope.name == name and route.taken(profile, owner)
        if taken and taken ~= true then
            fell[
                #fell + 1
            ] = {
                name = tostring(owner.name),
                why = type(taken) == "table" and table.concat(taken, "; ") or tostring(taken)
            }
        end
    end

    return writer.chunk(executable.fromChecked(compiled, VERSION, true))
end

-- What module fragment `case` answers lowered with `profile`, as text.
local function moduleRan(case, profile, fell)
    local results = table.pack(
        pcall(function()
            local body, failure = load(moduleBytes(case, profile, fell), "@" .. case.name, "b")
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

M.VERSION, M.CHUNKS, M.MODULES = VERSION, CHUNKS, MODULES
M.described, M.bytes, M.ran, M.moduleBytes, M.moduleRan = described, bytes, ran, moduleBytes, moduleRan

-- `pegraphstagetest`'s generated programs: the seed, the count, and each
-- option set of its first case, by label. `programs` is which programs a
-- set compiles: "all", the first `few`, or each program again "entered" a
-- third and two thirds of the way in.
M.GRAPH_STAGE = {
    seed = 20261211,
    count = 60,
    fullCount = 300,
    few = 20,
    sets = {
        {label = "promoted", programs = "all"},
        {label = "in memory", options = {promote = false}, programs = "all"},
        {label = "speculating", options = {speculate = true}, programs = "all"},
        {label = "speculating on integers", options = {speculate = true, integers = true}, programs = "all"},
        {label = "entered in the middle", options = {speculate = true}, programs = "entered"},
        {label = "quick", options = {speculate = true, pipeline = "quick"}, programs = "few"},
        {label = "no budget", options = {speculate = true, budget = {work = 0}}, programs = "few"},
        {
            label = "one round, unthreaded",
            options = {speculate = true, budget = {rounds = 1}, disabled = {thread = true}},
            programs = "few",
        },
    },
}

-- The programs set `set` compiles, from the `generated` list.
function M.programsOf(set, generated)
    if set.programs == "few" then
        local few = {}
        for i = 1, math.min(M.GRAPH_STAGE.few, #generated) do
            few[i] = generated[i]
        end
        return few
    elseif set.programs == "entered" then
        local entered = {}
        for _, p in ipairs(generated) do
            local count = #p.code // 16
            for _, at in ipairs({count // 3, 2 * count // 3}) do
                if at > 0 and at < count - 1 then
                    local copy = {}
                    for k, v in pairs(p) do
                        copy[k] = v
                    end
                    copy.entry = at
                    entered[#entered + 1] = copy
                end
            end
        end
        return entered
    end

    return generated
end

return M
