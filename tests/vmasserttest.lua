local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local program = require("program")
local fs = require("nupp.compiler.fs")

local regex = require("regex")
local HEREPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])

local HERE = fs.absolute(assert(HEREPATTERN:find(debug.getinfo(1, "S").source)?.:get(1)))
local env = envMod.new(fs.absolute(HERE .. "/.."))
local M = {}

local function checked(name, source)
    local path = fs.absolute(HERE .. "/" .. name .. ".nupp")
    local parsed = parser.parse(source, path)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg or "syntax errors")
    local diagnostics = check.check(parsed, path, env, {moduleName = name, strict = false})
    test.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg or "diagnostics")

    return parsed, path
end

local function compile(name, source)
    local result, path = checked(name, source)

    return program.run(result, name, path)
end

-- The core listing of what `compile` runs.
local function listed(name, source)
    local result, path = checked(name, source)

    return program.listing(result, name, path)
end

function M.statementAssertionsKeepTruthinessEffectsAndFailureMessage()
    local events, ok, message = compile(
        "vmasserttest.statement.fragment",
        [[
local events = ""
local function condition(): boolean
    events ..= "C"
    return true
end
assert(condition(), "successful condition")
assert(0, "zero is true")
assert("", "empty string is true")
local ok, problem = pcall(function(): nil
    assert(false, "assert failure marker")
end)
return events, ok, tostring(problem)
]]
    )
    test.eq(events, "C")
    test.eq(ok, false)
    test(message:has("assert failure marker"))
end

function M.shadowedAssertionsStillCallTheirFunction()
    local calls, value, message = compile(
        "vmasserttest.shadow.fragment",
        [[
local calls = 0
local seen: any = nil
local text = ""
local function replacement(value: any, message: string): nil
    calls += 1
    seen, text = value, message
end
local assert = replacement
assert(false, "replacement")
return calls, seen, text
]]
    )
    test.eq(calls, 1)
    test.eq(value, false)
    test.eq(message, "replacement")
end

function M.resultAssertionsAndDynamicMessagesKeepTheirValues()
    local first, message, events = compile(
        "vmasserttest.results.fragment",
        [[
local events = ""
local function message(): string
    events ..= "M"
    return "returned message"
end
local first, second = assert(0, message())
assert(true, message())
return first, second, events
]]
    )
    test.eq(first, 0)
    test.eq(message, "returned message")
    test.eq(events, "MM")
end

function M.successfulStatementAssertionsHaveAColdFailureCall()
    local source = [[
return function(value: any): nil
    assert(value, "condition failed")
end
]]
    local run = compile("vmasserttest.branch.fragment", source)
    -- The function tests the condition and calls `assert` only past the
    -- branch a true condition takes.
    local branch, call = false, false
    for _, fn in ipairs(listed("vmasserttest.branch.fragment", source).functions) do
        local counts = program.opcodes(fn)
        if counts.CallK and fn.what == "function" then
            branch = branch or (counts.JmpIfNot or 0) + (counts.JmpIf or 0) > 0
            call = true
        end
    end
    test(branch and call)
    run(true)
    local ok, message = pcall(run, false)
    test.eq(ok, false)
    test(tostring(message):has("condition failed"))
end

return M
