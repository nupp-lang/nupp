-- The cases the differential (pecappeddifferentialtest) and the tests that
-- own them read, so a case is never in one and not the other.
--
-- `pechunktest`'s runtime `load` chunks and module instances, each with what
-- running it gives; and `pegraphstagetest`'s generated programs: the seed, how
-- many, and the option sets each is compiled under.
local corechunk = require("nupp.compiler.vm.corechunk")
local program = require("nupp.compiler.vm.programgraph")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local writer = require("nupp.compiler.vm.coreartifact")
local route = require("nupp.compiler.pe.route")
local M = {}

local VERSION = 8

-- Each chunk by name: its text, the arguments it is called with, and whether
-- `load` was given an environment for it. `expected` is what running it
-- gives, as Lua 5.4 gives it.
local CHUNKS = {
    {
        name = "literal",
        text = "return 1 + 2, \"a\" .. \"b\", nil, true",
        expected = "boolean:true number:3 string:ab nil:nil boolean:true"
    },
    {
        name = "arguments",
        text = "local a, b = ...\nreturn a + b, select(\"#\", ...), ...",
        arguments = {3, 4, 5},
        expected = "boolean:true number:7 number:3 number:3 number:4 number:5"
    },
    {
        name = "globals",
        text = [[
pechunkCounter = (pechunkCounter or 0) + 1
pechunkCounter = pechunkCounter + 1
local seen = pechunkCounter
pechunkCounter = nil
return seen, type(print), tostring(pechunkMissing)
]],
        expected = "boolean:true number:2 string:function string:nil"
    },
    {
        name = "globalFunction",
        -- A function statement naming a global, and a read of that global
        -- from another function.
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
]],
        expected = "boolean:true number:8 number:1"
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
]],
        expected = "boolean:true number:4 number:3 number:1 number:3"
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
]],
        expected = "boolean:true number:25 string:ALPHA BETA GAMMA number:-1 string:a1,3,2,1"
    },
    {
        name = "gotos",
        -- A goto other than to the label that ends its loop.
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
]],
        expected = "boolean:true number:3"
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
]],
        expected = "boolean:true boolean:false string:errors:2: chunk raised boolean:true number:2 boolean:false number:7"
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
]],
        expected = "boolean:true string:15 string:hi! number:2 number:3 number:-15"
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
]],
        expected = "boolean:true number:1 number:2 number:3 nil:nil number:4 number:1 nil:nil number:1 number:1 number:2 number:3"
    },
    {
        name = "operators",
        text = [[
local a, b = 7, 2
local nothing
return a // b, a % b, a / b, a ^ b, a & b, a | b, a ~ b, a << b, a >> b, ~a
]],
        expected = "boolean:true number:3 number:1 number:3.5 number:49.0 number:2 number:7 number:5 number:28 number:1 number:-8"
    },
    {
        name = "comparisons",
        text = [[
local a, b = 7, 2
local nothing
return a == b, a ~= b, a < b, a <= b, not a, nothing or "none", nothing and 1, a .. b, 1 < 2 and "y" or "n"
]],
        expected = "boolean:true boolean:false boolean:true boolean:false boolean:false boolean:false string:none nil:nil string:72 string:y"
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
        -- (`dofile("tests/groups.nupp")`) and taskstest /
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
    {
        name = "labels",
        -- Labels in nested blocks and loops, whose regions overlap.
        text = [[
local log = {}
local function f(a, b)
    do
        if a then
            goto one
        end
        log[#log + 1] = "x"
        do
            if b then
                goto two
            end
        end
        log[#log + 1] = "y"
        ::one::
        log[#log + 1] = "1"
        ::two::
        log[#log + 1] = "2"
    end
    while a do
        for _, k in ipairs({1, 2, 3}) do
            if k == 2 and b then
                goto done
            end
            if k == 3 then
                goto again
            end
            log[#log + 1] = k
        end
        ::again::
        a = false
    end
    ::done::
    return #log
end
return f(false, false), f(true, false), f(false, true), f(true, true), table.concat(log, " ")
]],
        expected = "boolean:true number:4 number:8 number:10 number:13 string:x y 1 2 1 2 1 2 x 2 1 2 1"
    },
    {
        name = "headerTransfers",
        -- `break` and `continue` in the test of a `while` or `repeat` are the
        -- loop's that one stands in.
        text = [[
local log = {}
for i = 1, 3 do
    while do
        if i == 1 then continue
        elseif i == 2 then break end
        yield false
    end do
        log[#log + 1] = "body"
    end
    log[#log + 1] = "a" .. i
end
for i = 1, 4 do
    for k = 1, 2 do
        repeat
            log[#log + 1] = "r" .. i
            if i == 4 then break end
        until do if i == 1 then continue end if i == 2 then break end yield true end
        log[#log + 1] = "b" .. i
        do break end
    end
end
local n = 0
for i = 1, 3 do
    while do
        while do if n % 3 == 1 then n = n + 1 break end n = n + 1 yield false end do end
        yield n < 8
    end do
        log[#log + 1] = "c" .. i
    end
end
return table.concat(log, " "), n
]],
        expected = "boolean:true string:r1 r1 r2 r3 b3 r4 b4 c1 number:2"
    },
    {
        name = "loopGotos",
        -- A goto that continues its loop, one past the end of it, and one out
        -- of two loops, with a capture made on the way.
        text = [[
local r = {}
for i = 1, 4 do
    local x = i * 2
    if i == 2 then
        goto skip
    end
    if i == 3 then
        goto tail
    end
    r[#r + 1] = "a" .. x
    ::skip::
    r[#r + 1] = "b" .. i
    do
        local f = function()
            return x
        end
        if f() == 8 then
            goto tail
        end
    end
    r[#r + 1] = "c" .. i
    ::tail::
end
local last
while true do
    for j = 1, 10 do
        if j == 4 then
            goto out
        end
        last = j
    end
end
::out::
return table.concat(r, " "), last
]],
        expected = "boolean:true string:a2 b1 c1 b2 c2 a8 b4 number:3"
    },
    {
        name = "stoppedLoops",
        -- Loops of known bounds that meet a value known only as they run: what
        -- a call answers, a raise and a limit that is text.
        text = [[
local total = 0
for i = 1, 3 do
    total = total + #tostring(i)
    if total > 2 then
        total = total + 10
    end
end
local compared, why = pcall(function()
    local n = 0
    for i = 1, 3 do
        if i < "a" then
            n = n + 1
        end
    end
    return n
end)
local stepped, zero = pcall(function()
    local n = 0
    for i = 1, 3, 0 do
        n = n + 1
    end
    return n
end)
return total, compared, why, stepped, zero
]],
        expected = "boolean:true number:13 boolean:false string:stoppedLoops:11: attempt to compare number with string boolean:false string:stoppedLoops:19: 'for' step is zero"
    },
    {
        name = "globalLoop",
        -- A global a loop stores.
        text = [[
for i = 1, 3 do
    pechunkLast = i
end
local last = pechunkLast
pechunkLast = nil
return last
]],
        expected = "boolean:true number:3"
    },
    {
        name = "heldLibrary",
        -- A library table as a value two paths give.
        text = [[
local library = os and math or string
local name = print and "max" or "min"
return library[name](1, 2), library.max(4, 3)
]],
        expected = "boolean:true number:2 number:4"
    },
    {
        name = "undeclaredMember",
        -- A function stored in a table no local names.
        text = [[
pechunkTable = {}
function pechunkTable.sum(a, b)
    return a + b
end
local sum = pechunkTable.sum(1, 2)
pechunkTable = nil
return sum
]],
        expected = "boolean:true number:3"
    },
    {
        name = "fenced",
        text = "x = 1\ny = (y or 0) + 2\nreturn x + y, print == nil",
        sandboxed = true,
        expected = "boolean:true number:3 boolean:true"
    },
    {name = "empty", text = "", expected = "boolean:true"},
    {
        name = "varargTail",
        text = "local function f(...) return ... end\nreturn f(...)",
        arguments = {1, nil, 3},
        expected = "boolean:true number:1 nil:nil number:3"
    }
}

-- Checked Nupp fragments, each compiled as a module instance
-- (`corechunk.compileModule`), with what it answers as text. Several are the
-- smallest program found for a suite that fails or failed with module
-- instances, named beside it; a `prelude` holds what a fragment
-- declares outside its body.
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
        -- A record a function declares.
        name = "localRecord",
        text = [[
local record Point
    x: integer
end
return Point(x = 2).x
]],
        expected = "number:2"
    },
    {
        -- Each logical operator skips its right side when the left one decides,
        -- as a value and as a condition.
        name = "logicalOperators",
        text = [[
local calls = 0
local function told(value: any): any
    calls += 1
    return value
end
local function pick(a: any, b: any): string
    local both = a and told(b)
    local either = a or told(b)
    local out = tostring(both) .. tostring(either) .. tostring(not a) .. tostring(a ~= b)
    if not a and b ~= nil or a == b then
        out ..= "t"
    end
    while not (a and b) or calls > 90 do
        out ..= "w"
        break
    end
    return out
end
return pick(1, 2) .. " " .. pick(nil, 2) .. " " .. pick(false, nil) .. " " .. pick(3, 3) .. " " .. calls
]],
        expected = "string:21falsetrue nil2truetruetw falseniltruetruew 33falsefalset 4"
    },
    {
        -- operatortest / compoundNilCoalescingAssign and
        -- compoundAssignmentEvaluatesThePrefixOnce: the place is evaluated
        -- once, the value only where the place holds nil, and the place is
        -- written either way.
        name = "coalescingAssignment",
        text = [[
local log: {string} = {}
local function say(text: string, value: any): any
    log[#log + 1] = text
    return value
end
local function fill(value: any): any
    value ??= say("v", 5)
    return value
end
local writes = 0
local record Held
    label: string
    function __index(self, key: string): any
        return key == "has" and 1 or nil
    end
    function __newindex(self, key: string, value: any): nil
        writes += 1
        log[#log + 1] = key .. "=" .. tostring(value)
    end
end
local held = Held(label = "held")
local function place(text: string): Held
    log[#log + 1] = text
    return held
end
local first, second, third = fill(nil), fill(false), fill(1)
place("o")["has"] ??= say("no", 2)
place("o")[say("k", "lacks") as string] ??= say("yes", 3)
local captured: any = nil
local function set(): nil
    captured ??= say("c", 7)
end
set()
set()
return tostring(first) .. tostring(second) .. tostring(third) .. tostring(captured), writes, table.concat(log, " ")
]],
        expected = "string:5false17 number:2 string:v o has=1 o k yes lacks=3 c"
    },
    {
        -- operatortest / safeNavigationAssignmentTargets: a suppressed
        -- assignment evaluates neither its key nor its value, and the
        -- receiver is evaluated once.
        name = "optionalTargets",
        text = [[
local log: {string} = {}
local function say(text: string, value: any): any
    log[#log + 1] = text
    return value
end
local function write(t: any): string
    say("r", t)?.x = say("v", 1)
    say("r", t)?.[say("k", "y")] = say("v", 2)
    t?.x += 4
    t?.z ??= say("d", 9)
    t?.[say("k", "y")] *= 3
    say("e", nil)
    if t == nil then
        return "nil"
    end
    return t.x .. "," .. t.y .. "," .. t.z
end
local function looped(list: any): integer
    local count: integer = 0
    for i = 1, 4 do
        list[i]?.n += do
            if i == 3 then
                continue
            end
            yield i
        end
        count += 1
    end
    return count
end
local rows: any = {{n = 1}, nil, {n = 3}, {n = 4}}
local count = looped(rows)
return write({}), write(nil), count, rows[1].n + rows[3].n * 10 + rows[4].n * 100, table.concat(log, "")
]],
        expected = "string:5,6,9 string:nil number:3 number:832 string:rvrkvdkerre"
    },
    {
        -- Loops of known bounds around calls that are made, not computed:
        -- each is left a loop, so one checked call is one call site.
        name = "loopsThatCall",
        prelude = [[
local count: integer = 0
local function bump(): nil
    count += 1
end
local function add(by: integer): integer
    count += by
    return count
end
local function square(value: integer): integer
    return value * value
end
local function checked(value: integer): integer
    if value == 2 then
        error("two", 0)
    end
    return value
end
]],
        text = [[
local function skips(a: any): nil
    for i = 1, 3 do
        bump()
    end
    if a then
        goto done
    end
    bump()
    ::done::
end
local function denies(a: any): any
    for i = 1, 2 do
        for j = 1, 2 do
            bump()
        end
    end
    return not a
end
local function negates(a: any): string
    local total: integer = 0
    for i = 1, 2 do
        total += square(i) + add(i)
    end
    for i = 1, 2 do
        total += square(i)
    end
    return tostring(not a) .. total
end
local function raises(): integer
    local total: integer = 0
    for i = 1, 3 do
        total += checked(i)
    end
    return total
end
skips(1)
skips(nil)
local denied = denies(1)
local negated = negates(nil)
local ok, why = pcall(raises)
return denied, negated, ok, why, count
]],
        expected = "boolean:false string:true36 boolean:false string:two number:14"
    },
    {
        -- Dropped owners refilled by one assignment, the last from a call
        -- that ends its list: each stays open to the end of the function.
        name = "refillsOfSeveralOwners",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    log[#log + 1] = "o" .. id
    return R(id = id)
end
local function use(borrows r: R): integer
    log[#log + 1] = "u" .. r.id
    return r.id
end
]],
        text = [[
local function run(again: any): integer
    local a = open(1)
    local b = open(2)
    own.drop(a)
    own.drop(b)
    a, b = open(3), open(4)
    local total = use(a) + use(b)
    if again then
        own.drop(b)
        local count: integer
        count, b = 7, open(5)
        total += count + use(b)
    end
    return total
end
return run(nil), run(true), table.concat(log, " ")
]],
        expected = "number:7 number:19 string:o1 o2 c1 c2 o3 o4 u3 u4 c4 c3 o1 o2 c1 c2 o3 o4 u3 u4 c4 o5 u5 c5 c3"
    },
    {
        -- A value an optional target receives is the temporary's of the
        -- assignment, which closes where the target is present; the key and
        -- the value run in order.
        name = "optionalTargetsThatReadOwners",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    log[#log + 1] = "o" .. id
    return R(id = id)
end
local function use(borrows r: R): integer
    log[#log + 1] = "u" .. r.id
    return r.id
end
]],
        text = [[
local function run(t: any): any
    t?.x = use(open(1))
    t?.[use(open(2))] = use(open(3))
    t?.x += use(open(4))
    log[#log + 1] = "|"
    return t and t.x + t[2]
end
return run({}), run(nil), table.concat(log, " ")
]],
        expected = "number:8 nil:nil string:o1 u1 c1 o2 u2 o3 u3 c3 c2 o4 u4 c4 | |"
    },
    {
        -- automaticdestructiontest /
        -- aFieldMovedOnOnePathIsStillDroppedWithTheRecordOnTheOther.
        name = "dropOfAPartlyMovedOwner",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    return R(id = id)
end
local record Pair
    first: affine(R, close)
    second: affine(R, close)
end
local function consume(takes r: affine(R, close)): nil
    log[#log + 1] = "t" .. r.id
    own.drop(r)
end
]],
        text = [[
local function run(flag: boolean): nil
    local pair = Pair(first = open(1), second = open(2))
    if flag then
        consume(pair.first)
    end
    own.drop(pair)
    log[#log + 1] = "|"
end
run(true)
run(false)
return table.concat(log, " ")
]],
        expected = "string:t1 c1 c2 | c2 c1 |"
    },
    {
        -- comptimetest: compile-time declarations inside a function and a
        -- nested block, which nothing runs.
        name = "comptimeDeclarations",
        text = [[
@comptime local function double(value: integer): integer
    return value * 2
end
local total: integer = 1
do
    @comptime local function addDouble(left: integer, right: integer): integer
        return left + double(right)
    end
    const ANSWER: integer = comptime do
        return addDouble(2, 20)
    end
    total += ANSWER
end
return total
]],
        expected = "number:43"
    },
    {
        -- ownershiptest: a foreign function declared inside a function, which
        -- one inside it calls.
        name = "nestedForeign",
        text = [[
cdef function strlen(s: cstring): integer
local function measure(s: string): integer
    return strlen(s)
end
local function twice(s: string): integer
    local function inner(): integer
        return strlen(s) * 2
    end
    return inner()
end
return measure("abc"), twice("ab")
]],
        expected = "number:3 number:4"
    },
    {
        -- comptimetest / materializesAFactoryWithOrdinaryRuntimeInputs: a
        -- compile-time value that is code, whose closures are not in the
        -- source.
        name = "materializedFactory",
        text = [[
const build: function(nupp.__MaterializationTestInput): nupp.__MaterializedTest = comptime do
    return nupp.__materializationTest.factory()
end
const made = build({value = 37} as nupp.__MaterializationTestInput)
return made.value, made.nodes
]],
        expected = "number:37 number:1"
    },
    {
        -- The same at the module's level, whose initializer makes the closures.
        name = "materializedByTheModule",
        prelude = [[
const build: function(nupp.__MaterializationTestInput): nupp.__MaterializedTest = comptime do
    return nupp.__materializationTest.factory()
end
const made = build({value = 37} as nupp.__MaterializationTestInput)
]],
        text = [[
return made.value, made.nodes
]],
        expected = "number:37 number:1"
    },
    {
        -- A struct's last field given a call through a cast, which is one value
        -- and no list of results.
        name = "structOfCastCalls",
        prelude = [[
cdef function strlen(s: string): uint64
local struct P
    x: integer
end
local struct Q
    x: integer
    y: integer
end
cdef struct C
    x: int32
    y: float64
end
local box: any = {f = function(): ...any return 3, 4 end}
local top = tostring(P(tonumber("3") as integer).x) .. P(box.f() as integer).x .. P(strlen("abcd") as any).x
    .. Q(1, box.f() as any as integer).y .. C(1, box.f() as float64).y .. C(box.f() as int32, 1).x
]],
        text = [[
local function f(): string
    return tostring(P(tonumber("3") as integer).x) .. P(box.f() as integer).x .. P(strlen("abcd") as any).x
        .. Q(1, box.f() as any as integer).y .. C(1, box.f() as float64).y .. C(box.f() as int32, 1).x
end
return top, f()
]],
        expected = "string:33433.03 string:33433.03"
    },
    {
        -- A call that may give several results, last in a foreign call: it is
        -- evaluated once and gives every one, cast or not, and more than the
        -- function takes raise.
        name = "foreignCallOfACall",
        prelude = [[
cdef function labs(n: int64): int64
local calls: integer = 0
local box: any = {f = function(): ...any calls += 1 return -3 end}
local many: any = {f = function(): ...any calls += 1 return -3, 4 end}
local out = ""
for i = 1, 2 do
    out ..= tostring(labs(box.f())) .. tostring(labs(box.f() as int64))
end
out ..= tostring(labs(box.f()))
]],
        text = [[
local function f(...: any): integer
    for i = 1, 2 do
        _ = ...
    end
    return labs(box.f())
end
local function raised(call: function(): any): string
    local ok, why = pcall(call)
    return tostring(ok) .. tostring(tostring(why):match("[^:]*$"))
end
for i = 1, 2 do
    out ..= raised(function(): any return labs(many.f()) end)
end
return out, f(1), raised(function(): any return labs(many.f() as int64) end), calls
]],
        expected = "string:33333false its argument count differsfalse its argument count differs number:3 "
        .. "string:false its argument count differs number:9"
    },
    {
        -- Owners an expression-bodied function and a switch's value lend, which
        -- close with the function and with the statement the switch is in.
        name = "ownersOfExpressions",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    return R(id = id)
end
local function use(borrows r: R): integer
    log[#log + 1] = "u" .. r.id
    return r.id
end
local function note(value: string): string
    log[#log + 1] = value
    return value
end
]],
        text = [[
local short = || -> use(open(3))
local a = short()
local b = switch use(open(4)) do case 4 -> note("n4") else -> "other" end
note(switch use(open(5)) do case 5 -> note("n5") else -> "other" end)
return a, b, table.concat(log, " ")
]],
        expected = "number:3 string:n4 string:u3 c3 u4 n4 c4 u5 n5 n5 c5"
    },
    {
        -- Owners lent, taken and cast on the left of `??`, and lent by the
        -- target of a compound assignment: each is evaluated first, whatever
        -- follows, and closes with its statement, or where it is taken.
        name = "ownersOnTheLeftOfCoalesce",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    return R(id = id)
end
local function use(borrows r: R): integer?
    log[#log + 1] = "u" .. r.id
    return r.id > 4 and r.id or nil
end
local function consume(takes o: affine(R, close)): integer?
    local n = o.id
    own.drop(o)
    return n
end
local function note(value: any): any
    log[#log + 1] = "n" .. tostring(value)
    return value
end
local held: any = {}
local function lend(borrows r: R): any
    log[#log + 1] = "l" .. r.id
    return held
end
for i = 1, 1 do
    note(use(open(5)) ?? 1)
    lend(open(1)).v ??= 4
end
]],
        text = [[
note(use(open(4)) ?? note(1))
note(consume(open(6)) ?? 1)
note((use(open(7)) as any) ?? 1)
local x = use(open(8)) ?? 2
note(x)
lend(open(2)).v ??= note(5)
lend(open(3)).v += 1
return held.v, table.concat(log, " ")
]],
        expected = "number:5 string:u5 n5 c5 l1 c1 u4 n1 n1 c4 c6 n6 u7 n7 c7 u8 c8 n8 l2 c2 l3 c3"
    },
    {
        -- An owner a statement lends closes as the statement ends, before the
        -- next one runs: with an or-exit in it, in a `do` expression, an `if` in
        -- one and a switch's arm, and where the statement stores what a `do`
        -- expression gives.
        name = "ownersCloseBeforeTheNextStatement",
        prelude = [[
local log: {string} = {}
local function note(text: string): nil
    log[#log + 1] = text
end
local record R
    id: integer
end
local function close(takes r: R): nil
    note("c" .. r.id)
end
local function open(id: integer): affine(R, close)
    note("o" .. id)
    return R(id = id)
end
local function maybe(borrows r: R): integer?
    return r.id < 9 and r.id or nil
end
local function sum(a: integer, b: integer): integer
    return a + b
end
local box: any = {}
local function lend(borrows r: R): any
    return box
end
for i = 8, 10 do
    local r = do
        local q = maybe(open(i)) or continue
        note("b" .. q)
        yield q
    end
    note("r" .. r)
end
lend(open(1)).v = do
    local q = maybe(open(2)) ?? 0
    note("b" .. q)
    yield q
end
note("top")
]],
        text = [[
local function inDo(n: integer): any
    note("|")
    local r = do
        local q = sum((maybe(open(1)) or return), (maybe(open(n)) or return))
        note("b" .. q)
        if q > 3 then
            local w = maybe(open(4)) or return
            note("i" .. w)
            yield w
        end
        _ = maybe(open(3)) or return
        note("l")
        yield q
    end
    note("r" .. r)
    return r
end
local function inArm(n: integer): any
    note("|")
    return switch maybe(open(n)) do
        case 1 -> do
            local q = maybe(open(2)) or return
            note("b" .. q)
            yield q
        end
        else -> 0
    end
end
local function around(): any
    note("|")
    lend(open(1)).v = do
        do
            local held = open(2)
            note("h")
        end
        lend(open(3)).w = do
            local q = maybe(open(4)) or return
            note("b" .. q)
            yield q
        end
        note("m")
        yield 5
    end
    note("a")
    coroutine.wrap(function(): any
        box[maybe(open(1))] = do
            local q = maybe(open(5)) ?? 0
            note("k" .. q)
            yield q
        end
        note("n")
    end)()
    return switch maybe(open(6)) do
        else -> do
            note("s" .. tostring(maybe(open(7))))
            yield box.v
        end
    end
end
-- Loops that start to run as the function is built, and turn out to call.
local function afterLoops(n: integer): any
    note("|")
    for k = 1, 2 do note("k" .. k) end
    for k = 3, 4 do note("k" .. k) end
    for k = 5, 6 do note("k" .. k) end
    for k = 7, 8 do note("k" .. k) end
    local q = sum((maybe(open(1)) or return), (maybe(open(n)) or return))
    note("q" .. q)
    local w = switch maybe(open(3)) do
        case 3 -> 4
        else -> 5
    end
    note("w" .. w)
end
inDo(2) inDo(3) inDo(9) inArm(1) inArm(3) afterLoops(2) afterLoops(9)
return around(), table.concat(log, " ")
]],
        expected = "number:5 string:o8 c8 b8 r8 o9 c9 o10 c10 o1 o2 c2 b2 c1 top"
        .. " | o1 o2 c2 c1 b3 o3 c3 l r3"
        .. " | o1 o3 c3 c1 b4 o4 c4 i4 r4"
        .. " | o1 o9 c9 c1"
        .. " | o1 o2 c2 b2 c1"
        .. " | o3 c3"
        .. " | k1 k2 k3 k4 k5 k6 k7 k8 o1 o2 c2 c1 q3 o3 c3 w4"
        .. " | k1 k2 k3 k4 k5 k6 k7 k8 o1 o9 c9 c1"
        .. " | o1 o2 h c2 o3 o4 c4 b4 c3 m c1 a o1 o5 c5 k5 c1 n o6 o7 s7 c7 c6"
    },
    {
        -- Operands and arguments the build knows to be nil where the checker saw
        -- a number: one raises when it runs, if it does, and an or-exit always
        -- taken never computes.
        name = "operandsKnownToBeNil",
        prelude = [[
local function none(): any
    return nil
end
local record H
    v: integer
    function twice(self, v: integer): integer
        return v * 2
    end
end
local h = H(v = 1)
local function raised(f: any): string
    local ok, why = pcall(f)
    return (tostring(why):gsub("^.-:%d+: ", ""))
end
]],
        text = [[
local log = ""
local function run(n: integer): any
    for i = 1, 3 do
        log = log .. i
        if i < n then
            log = log .. h:twice((none() or continue))
        end
        log = log .. "," .. h:twice((none() or break))
    end
    return h:twice((none() or return))
end
return run(1), run(3), log,
    raised(|| -> 1 < none()),
    raised(|| -> none() - h.v),
    raised(|| -> h.v * (true as any as integer)),
    raised(|| -> h:twice(nil as any as integer))
]],
        expected = "nil:nil nil:nil string:1123 string:attempt to compare number with nil"
        .. " string:attempt to perform arithmetic on a nil value"
        .. " string:attempt to perform arithmetic on a boolean value"
        .. " string:bad argument #2 (number expected, got nil)"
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
local calls = ""
local function stop(value: Resource): nil
    calls = calls .. "stop"
    error("stop failed")
end
local function release(value: Resource): nil
    calls = calls .. ",release"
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
    },
    {
        -- Records, an interface, a struct and a foreign function declared inside
        -- functions and loops, one capturing a local of the function around it.
        name = "localRecords",
        prelude = [[
local out = 0
for i = 1, 2 do
    local record P
        x: integer
        record Q
            z: integer
        end
        function again(self, n: integer): integer
            if n == 0 then
                return self.x
            end
            return P(x = self.x + 1):again(n - 1)
        end
    end
    out += P(x = i):again(3) + P.Q(z = 3).z
end
]],
        text = [[
local function outer(k: integer): function(integer): integer
    local base = k * 2
    local record Counter
        n: integer
        function bump(self, by: integer): integer
            base += by
            self.n += base
            return self.n
        end
    end
    local c = Counter(n = 1)
    return function(by: integer): integer
        return c:bump(by)
    end
end
local function plain(): number
    local interface Shape
        n: integer
    end
    local type Name = integer | string
    cdef function abs(n: int32): int32
    return abs(-4)
end
local f, g = outer(1), outer(5)
return out, f(1), f(1), g(1), plain()
]],
        expected = "number:15 number:4 number:8 number:12 number:4"
    },
    {
        -- Binding patterns inside a function.
        name = "localPatterns",
        prelude = [[
local record T
    a: integer
    b: integer
end
]],
        text = [[
local function f(t: T): integer
    local {a, b} = t
    const {a as c} = t
    return a * 100 + b * 10 + c
end
return f(T(a = 1, b = 2))
]],
        expected = "number:121"
    },
    {
        -- A yield before the end of a do expression and of a switch arm.
        name = "earlyYields",
        text = [[
local function nested(n: integer): any
    local v: any = do
        for i = 1, 5 do
            if i == n then
                yield i * 10
            end
        end
        local q = 3
        if n > 10 then
            yield q
        end
        q += 1
        do
            local z = q
            if n == 9 then
                yield z
            end
        end
        yield 0
    end
    return v
end
local function arm(n: integer): integer
    return switch n do
        case 1 -> do
            for i = 1, 3 do
                if i == 2 then
                    yield i
                end
            end
            yield 9
        end
        case 2 -> 5
        else -> 1
    end
end
local function among(t: {integer}, x: integer): any
    return 100 + (do
        for i, v in ipairs(t) do
            if v == x then
                yield i
            end
        end
        yield 0
    end)
end
return nested(3), nested(11), nested(9), nested(7), arm(1), arm(2), arm(3), among({1, 2}, 2), among({1}, 3)
]],
        expected = "number:30 number:3 number:4 number:0 number:2 number:5 number:1 number:102 number:100"
    },
    {
        -- A log call evaluates its arguments only where its level is on.
        name = "filteredLogs",
        prelude = [[
local calls: integer = 0
local function costly(n: integer): integer
    calls = calls + n
    return calls
end
]],
        text = [[
local kept = 1
debug.log.debug("%d", costly(1))
debug.log.debug("%d", do
    kept = 5
    yield costly(2)
end)
for i = 1, 2 do
    debug.log.debug("%d", do
        if i == 1 then
            break
        end
        yield costly(4)
    end)
    kept = kept + 10
end
return calls, kept
]],
        expected = "number:0 number:21"
    },
    {
        -- A `goto` by the owners a block declares: past one no path reaches,
        -- past a nested block's, to a label ending a `for` body, and from
        -- after one.
        name = "gotosByOwners",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    return R(id = id)
end
]],
        text = [[
local function unreached(a: any): string
    do
        if a then
            goto past
        end
        do
            return "r"
        end
        local owner = open(1)
        ::past::
        log[#log + 1] = "u"
    end
    return "s"
end
local function nested(a: any): nil
    if a then
        goto past
    end
    do
        local owner = open(2)
    end
    ::past::
    log[#log + 1] = "n"
end
local function ending(a: any): nil
    for i = 3, 4 do
        if a and i == 3 then
            goto last
        end
        local owner = open(i)
        ::last::
    end
end
local function after(a: any): nil
    local n = 0
    repeat
        n = n + 1
        local owner = open(5)
        if a then
            goto past
        end
        log[#log + 1] = "a"
        ::past::
    until n > 1
end
local first, second = unreached(true), unreached(nil)
nested(true)
nested(nil)
ending(true)
ending(nil)
after(true)
after(nil)
return first, second, table.concat(log, " ")
]],
        expected = "string:s string:r string:u n c2 n c4 c3 c4 c5 c5 a c5 a c5"
    },
    {
        -- A loop that is a function's first statement and leaves its first
        -- pass: the graph's places start with the first statement's.
        name = "leadingLoop",
        prelude = "local log: {string} = {}",
        text = [[
local function first(): integer
    for j = 1, 3 do
        log[j] = "pass"
        if true then
            break
        end
    end
    return #log
end
return first(), first()
]],
        expected = "number:1 number:1"
    },
    {
        -- A `do` or `switch` among other operands that every path leaves.
        name = "leftOperands",
        text = [[
local function g(a: integer, b: any): integer
    return a
end
local function one(): integer
    return g(1, do return 7 end) + 1
end
local function either(n: integer): integer
    for i = 1, 3 do
        local q = g(i, switch n do case 1 -> do return 4 end else -> do return 5 end end)
    end
    return 9
end
local function added(n: integer): integer
    for i = 1, 3 do
        local sum = i + (do
            if n == 1 then
                return 6
            end
            return 8
        end)
    end
    return 2
end
return one(), either(1), either(2), added(1), added(2)
]],
        expected = "number:7 number:4 number:5 number:6 number:8"
    },
    {
        -- The owners a goto or a yield leaves close on its path, innermost first.
        name = "ownersLeft",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    return R(id = id)
end
]],
        text = [[
local function f(n: integer): integer
    local a = open(1)
    for i = 1, 3 do
        local b = open(10 + i)
        do
            local c = open(20 + i)
            if i == n then
                goto out
            end
            if n == 9 then
                goto cont
            end
            log[#log + 1] = "b" .. (b.id + c.id)
        end
        log[#log + 1] = "t"
        ::cont::
    end
    log[#log + 1] = "e"
    ::out::
    log[#log + 1] = "o"
    return a.id
end
local function g(n: integer): any
    local v = do
        local a = open(1)
        for i = 1, 3 do
            local b = open(10 + i)
            if i == n then
                yield b.id
            end
        end
        yield a.id
    end
    return v
end
f(0)
f(2)
f(9)
log[#log + 1] = "|"
local x, y = g(2), g(7)
return x, y, table.concat(log, " ")
]],
        expected = "number:12 number:1 string:b32 c21 t c11 b34 c22 t c12 b36 c23 t c13 e o c1 b32 c21 t c11 c22 c12 o c1 c21 c11 c22 c12 c23 c13 e o c1 | c11 c12 c1 c11 c12 c13 c1"
    },
    {
        -- Loops over uint64 words, past the int64 range and of no iteration, and
        -- one of known words.
        name = "unsignedFor",
        text = [[
local function f(a: uint64, b: uint64, s: uint64): string
    local out = ""
    for i = a, b, s do
        out = out .. i .. ","
    end
    return out
end
local known = ""
for i = 1ULL, 3ULL do
    known = known .. i
end
return f(1ULL, 5ULL, 2ULL), f(18446744073709551613ULL, 18446744073709551615ULL, 1ULL), f(5ULL, 1ULL, 1ULL), known
]],
        expected = "string:1,3,5, string:18446744073709551613,18446744073709551614,18446744073709551615, string: string:123"
    },
    {
        -- Loops whose test or body computes on known uint64 words, which the
        -- evaluator leaves to the profile.
        name = "unsignedLoops",
        text = [[
local largest: uint64 = 18446744073709551615ULL
local n = 0
while largest > 18446744073709551610ULL do
    largest -= 1ULL
    n += 1
end
for i = 1, 2 do
    if largest < 0ULL then
        n += 100
    end
end
return tostring(largest), n, tostring(largest // 3ULL)
]],
        expected = "string:18446744073709551610 number:5 string:6148914691236517203"
    },
    {
        -- A limit that is text, read through `any`.
        name = "typedLimit",
        text = [[
local limit: any = "3"
local total = 0
for i = 1, limit do
    total = total + i
end
return total
]],
        expected = "number:6"
    },
    {
        -- The layout of a foreign struct.
        name = "foreignLayout",
        prelude = [[
cdef struct Pair
    x: int32
    y: float64
end
]],
        text = [[
local layouts: {[string]: any} = {Pair = types.layoutof(Pair)}
return layouts.Pair.size
]],
        expected = "number:16"
    },
    {
        -- A foreign function nothing holds as a value, declared before a branch.
        name = "foreignDeclarations",
        prelude = [[
cdef function malloc(size: uint64): voidptr
cdef function free(takes block: voidptr)
local score = 0
if os.time() > 1 then
    score = score + 1
end
local pointer = malloc(8ULL)
free(pointer)
]],
        text = [[
return score
]],
        expected = "number:1"
    },
    {
        -- Words compared, joined as text and made floats right after a call in
        -- a function that holds an owner, whose failure check is still to meet
        -- the path that goes on.
        name = "heldMerges",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    return R(id = id)
end
local function same(v: uint64): uint64
    return v
end
]],
        text = [[
local function compared(a: uint64, b: uint64): string
    local held = open(1)
    local out = ""
    if a >= same(b) then
        out = "y"
    end
    return out .. tostring(same(a) == same(b)) .. held.id
end
local function joined(a: uint64, b: uint64): string
    local held = open(2)
    return "<" .. a .. same(b) .. ">" .. held.id
end
local function divided(a: uint64, b: uint64): number
    local held = open(3)
    return a / same(b) + held.id
end
local largest = 18446744073709551615ULL
return compared(1ULL, 2ULL), compared(largest, 2ULL), compared(2ULL, 2ULL), joined(largest, 3ULL), divided(largest, 2ULL), table.concat(log, " ")
]],
        expected = "string:false1 string:yfalse1 string:ytrue1 string:<184467440737095516153>2 number:9.223372036854776e18 string:c1 c1 c1 c2 c3"
    },
    {
        -- A path into another module, read through the environment's `require`.
        name = "modulePaths",
        text = [[
local function option(i: integer): string?
    return io.cli.args[i]
end
return option(1000), type(io.cli.args)
]],
        expected = "nil:nil string:table"
    },
    {
        -- A switch on types whose patterns bind fields, read once the type
        -- matched and before the guard, which goes on to the next arm.
        name = "patternFields",
        prelude = [[
local record C
    r: integer
    k: string?
end
local record S
    w: integer
end
]],
        text = [[
local function area(s: C | S | integer): string
    return switch s do
        case is C as c {r as q, k} where q > 2 -> "big" .. tostring(q) .. (k or "-") .. tostring(c.r)
        case is C {r} -> do
            for i = 1, r do
                if i == 2 then
                    local two = "two"
                    yield two
                end
            end
            local small = "small" .. tostring(r)
            yield small
        end
        case is S {w} where w == 5 -> "five"
        case 7 -> "seven"
        else -> "other"
    end
end
return area(C(r = 3)), area(C(r = 4, k = "k")), area(C(r = 2)), area(C(r = 1)), area(S(w = 5)), area(S(w = 4)), area(7), area(8)
]],
        expected = "string:big3-3 string:big4k4 string:two string:small1 string:five string:other string:seven string:other"
    },
    {
        -- A `switch` or `do` that gives an owner, and an or-exit that does,
        -- where a call or a record among other operands takes it.
        name = "ownersChosen",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    log[#log + 1] = "o" .. id
    return R(id = id)
end
local function use(a: integer, takes r: affine(R, close)): integer
    local n = r.id
    own.drop(r)
    return a + n
end
local function may(n: integer): affine(R, close)?
    if n == 1 then
        return nil
    end
    return open(n)
end
local record Holder
    r: affine(R, close)
end
]],
        text = [[
local function switched(n: integer): integer
    return use(
        1,
        switch n do
            case 1 -> open(1)
            else -> do
                local x = open(5)
                if n == 3 then
                    error("bad", 0)
                end
                yield open(6)
            end
        end
    )
end
local function moved(n: integer): integer
    local a = open(1)
    return use(1, do
        if n == 1 then
            yield a
        end
        yield open(6)
    end)
end
local function pair(n: integer): integer
    local a, b = switch n do
        case 1 -> open(1)
        else -> open(3)
    end, open(4)
    local h = Holder(r = do
        yield open(7)
    end)
    return a.id + b.id + h.r.id
end
local function exits(n: integer): integer?
    local keep = open(9)
    return use(1, may(n) or return)
end
local out = switched(1) + switched(2)
local ok, why = pcall(switched, 3)
log[#log + 1] = "|"
out += moved(1) + moved(2)
log[#log + 1] = "|"
out += pair(1) + pair(2)
log[#log + 1] = "|"
return out, ok, why, exits(1), exits(2), table.concat(log, " ")
]],
        expected = "number:44 boolean:false string:bad nil:nil number:3 string:o1 c1 o5 o6 c5 c6 o5 c5 | o1 c1 o1 o6 c6 c1 | o1 o4 o7 c7 c4 c1 o3 o4 o7 c7 c4 c3 | o9 c9 o9 o2 c2 c9"
    },
    {
        -- A record whose constructor names one declared after it, at the top
        -- level and in a loop: the table of each is made as its block starts.
        name = "laterRecord",
        prelude = [[
local function invoke(make: any, ...: any): any
    return make(...)
end
local record Forward
    answer: integer
    constructor(self, value: Later)
        self.answer = 3
    end
    constructor(self, value: string)
        self.answer = 4
    end
end
local early = pcall(invoke, Forward, {})
local record Later
end
]],
        text = [[
local total = 0
for i = 1, 3 do
    local record Pick
        answer: integer
        constructor(self, value: After)
            self.answer = i
        end
        constructor(self, value: string)
            self.answer = 10 * i
        end
    end
    local record After
    end
    total += invoke(Pick, invoke(After)).answer + invoke(Pick, "text").answer
end
return early, invoke(Forward, invoke(Later)).answer, invoke(Forward, "text").answer, total
]],
        expected = "boolean:false number:3 number:4 number:66"
    }
}

-- Chunk `case`'s catalog, as `load` describes it.
local function described(case)
    local catalog, problem = corechunk.describe(case.text, case.name, "=" .. case.name, case.sandboxed == true)
    assert(catalog, problem)

    return catalog
end

-- The binary chunk of `case`.
local function bytes(case)
    local compiled = program.compile(described(case), route.profile())

    return writer.chunk(executable.fromChecked(compiled, VERSION, true))
end

-- What running `case` gives, as text.
local function ran(case)
    local env = case.sandboxed and {} or nil
    local fn = assert(load(bytes(case), "=" .. case.name, "b", env))
    local arguments = case.arguments or {}
    local results = table.pack(pcall(fn, arguments[1], arguments[2], arguments[3]))
    local out = {}
    for index = 1, results.n do
        out[index] = type(results[index]) .. ":" .. tostring(results[index])
    end

    return table.concat(out, " ")
end

-- The binary chunk of module fragment `case`, its body a function as a
-- fragment's is (tests/program.nupp).
local function moduleBytes(case)
    local display = "pechunk-" .. case.name .. ".nupp"
    local name = "pechunk" .. case.name
    local catalog, problem = corechunk.describeModule(
        (case.prelude or "") .. "return function(...: any): ...any " .. case.text .. "\nend\n",
        display,
        "@" .. display,
        name
    )
    assert(catalog, problem)
    local compiled = program.compile(catalog, route.profile())

    return writer.chunk(executable.fromChecked(compiled, VERSION, true))
end

-- What module fragment `case` answers, as text.
local function moduleRan(case)
    local results = table.pack(
        pcall(function()
            local body, failure = load(moduleBytes(case), "@" .. case.name, "b")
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
M.ran, M.moduleRan = ran, moduleRan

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
