local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local program = require("program")

local regex = require("regex")
local HEREPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])

local HERE = assert(HEREPATTERN:find(debug.getinfo(1, "S").source)?.:get(1))
local env = environment.new(HERE .. "/..")
local M = {}
local serial = 0

local function checked(source)
    serial = serial + 1
    local name = "numeric-for-" .. serial .. ".nupp"
    local parsed = parser.parse(source, name)
    test.eq(#parsed.errors, 0, "loop fixture syntax")
    for _, diagnostic in ipairs(checker.check(parsed, name, env)) do
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end

    return parsed, name
end

local function run(source)
    local parsed, name = checked(source)
    return program.run(parsed, (name:cutsuffix(".nupp")))
end

local COLLECT = [[
local values: {string} = {}
local library: any = math
]]
local SAVE = [[
    values[#values + 1] = tostring(library.type(i)) .. ":" .. tostring(i)
    if #values > 8 then error("numeric loop did not terminate") end
]]

function M.integerCountersStopBeforeSignedOverflowAndKeepTheirSubtype()
    for _, row in ipairs({
        {"1, 3", "integer:1,integer:2,integer:3"},
        {"9223372036854775806LL, 9223372036854775807LL", "integer:9223372036854775806,integer:9223372036854775807"},
        {
            "-9223372036854775807LL, -9223372036854775808LL, -1LL",
            "integer:-9223372036854775807,integer:-9223372036854775808"
        },
        {
            "9223372036854775807LL, -9223372036854775808LL, -9223372036854775808LL",
            "integer:9223372036854775807,integer:-1"
        },
        {
            "-9223372036854775808LL, 9223372036854775807LL, 9223372036854775807LL",
            "integer:-9223372036854775808,integer:-1,integer:9223372036854775806"
        },
        {"1LL, 2.5", "integer:1,integer:2"},
        {"3LL, 1LL, -1LL", "integer:3,integer:2,integer:1"},
    }) do
        test.eq(
            run(COLLECT .. "for i = " .. row[1] .. " do\n" .. SAVE .. "end\nreturn table.concat(values, \",\")"),
            row[2]
        )
    end
end

function M.unsignedCountersKeepTheirStaticOrderAcrossTheSignedBoundary()
    for _, row in ipairs({
        {
            "9223372036854775807ULL, 9223372036854775809ULL",
            "9223372036854775807ULL, 9223372036854775808ULL, 9223372036854775809ULL",
            3
        },
        {"18446744073709551614ULL, 18446744073709551615ULL", "18446744073709551614ULL, 18446744073709551615ULL", 2},
        {"1ULL, 18446744073709551615ULL, 18446744073709551615ULL", "1ULL", 1},
        {"0ULL, 18446744073709551615ULL, 9223372036854775808ULL", "0ULL, 9223372036854775808ULL", 2},
        {"1.0, 3ULL, 1.0", "1ULL, 2ULL, 3ULL", 3},
    }) do
        local source = "local expected: {uint64} = {" .. row[
            2
        ] .. "}\nlocal count: integer = 0\nlocal library: any = math\nfor i = " .. row[
            1
        ]
            .. [[ do
    count += 1
    if library.type(i) ~= "integer" then error("unsigned counter lost integer subtype") end
    if count > #expected then error("unsigned loop did not terminate") end
    if i ~= expected[count] then error("unsigned loop counter changed bits") end
end
return count
]]
        test.eq(run(source), row[3])
    end
end

function M.dynamicStepsSelectTheirActualModeAndDirection()
    local function source(start, stop, step)
        return COLLECT
            .. "local function walk(step: number): string\nfor i = "
            .. start
            .. ", "
            .. stop
            .. ", step do\n"
            .. SAVE
            .. "end\nreturn table.concat(values, \",\")\nend\nreturn walk("
            .. step
            .. ")"
    end

    test.eq(run(source("3LL", "1LL", "-1LL")), "integer:3,integer:2,integer:1")
    test.eq(run(source("1LL", "2LL", "0.5")), "float:1.0,float:1.5,float:2.0")
    test.eq(run(source("1.0", "2LL", "1LL")), "float:1.0,float:2.0")
end

function M.boundsAreEvaluatedOnceBeforeTheBodyBindingAndCapturesAreFresh()
    local calls, outer, result = run(
        [[
local calls = 0
local i = 7LL
local function bound(value: number): number
    calls += 1
    return value
end
local captures: {function(): number} = {}
for i = bound(i), bound(i + 2LL), bound(1LL) do
    captures[#captures + 1] = function(): number return i end
end
return calls, i, tostring(captures[1]()) .. "," .. tostring(captures[2]()) .. "," .. tostring(captures[3]())
]]
    )
    test.eq(calls, 3)
    test.eq(tostring(outer), "7")
    test.eq(result, "7,8,9")
end

function M.bodyMutationsCannotChangeTheCapturedControls()
    test.eq(
        run(
            [[
local first, last, increment = 1LL, 3LL, 1LL
local total = 0LL
for i = first, last, increment do
    first, last, increment = 99LL, -9LL, 0LL
    total += i
end
return total
]]
        ),
        6
    )
    test.eq(
        run([[
local total = 0LL
for i = 1LL, 4LL do
    if i == 2LL then continue end
    total += i
end
return total
]]),
        8
    )
end

function M.loopBodyAssignmentsAndShadowsKeepTheExistingPolicy()
    test.eq(
        run(
            [[
local count = 0
for _ = 1LL, 3LL do
    for _, value in ipairs({1}) do
        local _ = value
        count += _
    end
end
for i = 1LL, 3LL do
    i = 99LL
    count += 1
end
for i = 1LL, 3LL do
    local i = 7LL
    count += i
end
return count
]]
        ),
        27
    )
end

function M.zeroStepRaisesEvenWhenTheInitialRangeIsEmpty()
    for _, step in ipairs({"0LL", "0.0", "-0.0"}) do
        local parsed, name = checked("for i = 3LL, 1LL, " .. step .. " do end")
        local chunk, problem = program.load(parsed, (name:cutsuffix(".nupp")))
        test(chunk ~= nil, problem)
        local ok, message = pcall(chunk)
        test.eq(ok, false)
        test(tostring(message):has("'for' step is zero"))
    end
end

-- An integer initializer proves nothing about a local a compound assignment
-- writes: `stored += f` may leave a float in it, so it is no integer slot.
function M.compoundAccumulatorsKeepTheFloatsTheyAdd()
    test.eq(run("local stored = 0\nstored += 0.5\nreturn stored"), 0.5)
    test.eq(run("local stored = 0\nfor i = 1, 3 do stored += i / 2 end\nreturn stored"), 3.0)
    test.eq(run("local count = 0\nfor _ = 1, 3 do count += 1 end\nreturn count"), 3)
    test.eq(run("local stored = 0\nstored = stored + 0.5\nreturn stored"), 0.5)
end

return M
