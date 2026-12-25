-- Programs on the typed interpreter (nupp run --core typed): compiled by the
-- chunk compiler with the typed lowering on (nupp.compiler.vm.coretyping),
-- loaded and run in this process, where the runtime dispatches the typed
-- opcodes beside today's.
local test = require("assert")
local corechunk = require("nupp.compiler.vm.corechunk")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local bytecode = require("nupp.compiler.vm.corebytecode")
local coretarget = require("nupp.compiler.vm.coretarget")

local M = {}

local serial = 0

-- Runs `source` as a program, typed or not, and answers what its module
-- returns, or false and the error it raised.
local function run(source, typed)
    serial = serial + 1
    local display = ("typedrun%d.nupp"):format(serial)
    executable.useTyped(typed)
    local ok, bytes, problem = pcall(corechunk.compileProgram, source, display, "@" .. display, "main")
    executable.useTyped(false)
    assert(ok, bytes)
    assert(bytes, problem)

    return pcall(function()
        local value, failure = load(bytes, "@" .. display, "b")
        if failure ~= nil then
            error(failure, 0)
        end

        return value
    end)
end

-- Whether this process's runtime dispatches every typed opcode: one built by
-- an older compiler sends them to its invalid handler, and the lowering
-- leaves them out.
local function runtimeRunsTyped()
    local snapshot = coretarget.capture()
    for name, id in pairs(bytecode.typedIds()) do
        if not coretarget.supports(snapshot, (name:gsub("%.", "_")), id) then
            return false
        end
    end

    return true
end

-- Both interpreters answer the same for `source`.
local function same(source, expected)
    local ok, value = run(source, false)
    assert(ok, value)
    test.eq(value, expected, "today's interpreter")
    local typedOk, typedValue = run(source, true)
    assert(typedOk, typedValue)
    test.eq(typedValue, expected, "the typed interpreter")
end

function M.recursionOverIntegers()
    same(
        [[
local function fib(n: integer): integer
    if n < 2 then
        return n
    end
    return fib(n - 1) + fib(n - 2)
end

return fib(20)
]],
        6765
    )
end

function M.loopsCarryIntegersAndFloats()
    same(
        [[
local function sum(n: integer): integer
    local total: integer = 0
    for i = 1, n do
        total = total + i * 2 - 1
    end
    return total
end

local function mean(n: integer): float64
    local x: float64 = 0.0
    for i = 1, n do
        x = x + i / 2
    end
    return x / n
end

return tostring(sum(1000)) .. " " .. tostring(mean(1000))
]],
        "1000000 250.25"
    )
end

function M.loopsStopBeforeTheirCounterWraps()
    same(
        [[
local function up(from: integer): integer
    local count: integer = 0
    for _ = from, math.maxinteger do
        count = count + 1
    end
    return count
end

local function down(from: integer): integer
    local count: integer = 0
    for _ = from, math.mininteger, -1 do
        count += 1
    end
    return count
end

local function stepped(from: integer, step: integer): integer
    local count: integer = 0
    for _ = from, math.maxinteger, step do
        count += 1
    end
    return count
end

return tostring(up(math.maxinteger - 2)) .. " " .. tostring(down(math.mininteger + 1))
    .. " " .. tostring(stepped(math.maxinteger - 10, 4))
]],
        "3 2 3"
    )
end

function M.integerDivisionRoundsDown()
    same(
        [[
local function quotients(a: integer, b: integer): string
    return tostring(a // b) .. " " .. tostring(a % b) .. " " .. tostring(-a // b) .. " " .. tostring(-a % b)
end

return quotients(7, 2)
]],
        "3 1 -4 1"
    )
end

function M.typedValuesReachUntypedCode()
    same(
        [[
local function label(n: integer): string
    local doubled = n * 2
    local parts = {}
    parts[#parts + 1] = doubled
    return tostring(parts[1]) .. "/" .. tostring(doubled + 0.5)
end

return label(21)
]],
        "42/42.5"
    )
end

function M.integerOverflowTrapsOnlyWhenTyped()
    if not runtimeRunsTyped() then
        return
    end
    local source = [[
local function grow(n: integer): integer
    local x = n
    for _ = 1, 70 do
        x = x * 2
    end
    return x
end

return grow(1)
]]
    local ok, value = run(source, false)
    test(ok, value)
    local typedOk, problem = run(source, true)
    test.eq(typedOk, false)
    test(tostring(problem):find("integer overflow", 1, true) ~= nil, tostring(problem))
end

function M.valuesTypedByTheirVariablesComputeUnboxed()
    -- A table's element read into an integer variable, a loop-carried sum
    -- it feeds, and a value that arrives tagged into a typed loop parameter.
    same(
        [[
local values: {integer} = {3, 4, 5}
local sum: integer = 0
for index = 1, #values do
    local value: integer = values[index]
    sum = sum + value * index
end
local scale: float64 = 0.5
local total: float64 = 0.0
for index = 1, 4 do
    local step: float64 = values[1] + 0.0
    total = total + step * scale * index
end
return sum * 1000 + math.floor(total)
]],
        26015
    )
end

function M.elementsReadDirectlyIntoArithmeticAgree()
    -- An element added straight to a running total and a string compared
    -- beside an integer count: their checked kinds follow them through the
    -- build, so the element and the total compute unboxed and the string is
    -- never taken for a number.
    same(
        [[
local function sum(t: {integer}): integer
    local total: integer = 0
    for i = 1, #t do
        total = total + t[i] * i
    end
    return total
end

local function count(xs: {string}, wanted: string): integer
    local n: integer = 0
    for _, x in ipairs(xs) do
        if x == wanted then
            n = n + 1
        end
    end
    return n
end

return sum({3, 4, 5}) * 100 + count({"a", "b", "a"}, "a")
]],
        2602
    )
end

function M.registersSharedByLivenessKeepEachValue()
    -- Values swapped and rotated around a loop: an edge's typed copies read
    -- every register before they write one.
    same(
        [[
local function rotate(n: integer): integer
    local a: integer, b: integer, c: integer = 1, 2, 3
    for _ = 1, n do
        a, b, c = b, c, a + b
    end
    return a * 10000 + b * 100 + c
end

return rotate(5)
]],
        60811
    )
end

function M.integerDivisionByZeroRaisesWhatUntypedCodeRaises()
    if not runtimeRunsTyped() then
        return
    end
    for _, operator in ipairs({"//", "%"}) do
        local source = (
            "local function divide(a: integer, b: integer): integer\n    return a %s b\nend\n\nreturn divide(1, 0)\n"
        ):format(operator)
        local typedOk, typedProblem = run(source, true)
        local untypedOk, untypedProblem = run(source, false)
        test.eq(typedOk, false, operator)
        test.eq(untypedOk, false, operator)
        -- Each run names its own chunk; the message after it is the same.
        test.eq(tostring(typedProblem):match(":%d+: (.*)$"), tostring(untypedProblem):match(":%d+: (.*)$"), operator)
    end
end

return M
