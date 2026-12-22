local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local program = require("program")
local stdlib = require("nupp.compiler.stdlib")

local HERE = require("helpers.paths").tests
local env = envMod.new(HERE .. "/..")
local M = {}

local function compile(source)
    local parsed = parser.parse(source, "math-namespace.nupp")
    test.eq(#parsed.errors, 0)
    for _, diagnostic in ipairs(check.check(parsed, "math-namespace.nupp", env)) do
        assert(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end

    return parsed, function()
        return program.run(parsed, "mathnamespace", "math-namespace.nupp")
    end
end

function M.unsupportedMathMembersAreRejectedAsCallsAndValues()
    local names = {"cosh", "deg", "frexp", "ldexp", "modf", "rad", "sinh", "tanh"}
    for _, name in ipairs(names) do
        local field = "math." .. name
        local args = name == "ldexp" and "(0.5, 2)" or "(0.5)"
        for _, source in ipairs({"return " .. field .. args, "return " .. field}) do
            local parsed = parser.parse(source, "math-namespace.nupp")
            test.eq(#parsed.errors, 0)
            local diagnostics = check.check(parsed, "math-namespace.nupp", env)
            test.eq(#diagnostics, 1, source)
            test.eq(diagnostics[1].code, "NUPP2004", source)
        end
    end
end

function M.finalMathCallsKeepTheExistingNumericContracts()
    local parsed, code = compile(
        [[
local family = math.u32
local div = family.div
local wrapped: uint32 = div(family.wrap(-1), family.wrap(-1))
local bits: uint32 = math.f32.tobits(math.f32.narrow(1))
return wrapped, bits, math.lerp(10, 20, 0.25)
]]
    )
    assert(parsed.effects["stdlib.math"], "the final surface retains its runtime dependency")
    local wrapped, bits, interpolated = code()
    test.eq(wrapped, 1)
    test.eq(bits, 0x3f800000)
    test.eq(interpolated, 12.5)
end

-- The C-library math functions (#296), each with arguments its direct call
-- answers for.
local LIBRARY_MATH = {
    {name = "sin", args = "0.5"},
    {name = "cos", args = "0.5"},
    {name = "tan", args = "0.5"},
    {name = "asin", args = "0.5"},
    {name = "acos", args = "0.5"},
    {name = "atan", args = "0.5"},
    {name = "exp", args = "0.5"},
    {name = "log", args = "8.0"},
    {name = "log", args = "8.0, 2.0"},
    {name = "fmod", args = "7.5, 2.0"},
}

-- One fragment per function: `form` is the expression under test, with
-- `NAME` for the function name and `ARGS` for its arguments, compared with
-- the direct call on plain operands. `aot` runs the form inside an `@aot`
-- function.
local function libraryForm(form, aot)
    for _, case in ipairs(LIBRARY_MATH) do
        local params, passed = {}, {}
        for index = 1, select(2, case.args:gsub(",", ",")) + 1 do
            params[index] = "a" .. index .. ": number"
            passed[index] = "same(a" .. index .. ")"
        end
        local expression = form:gsub("NAME", case.name)
            :gsub("CALLED", table.concat(passed, ", "))
            :gsub("PLAIN", (table.concat(passed, ", "):gsub("same%((a%d)%)", "%1")))
        local source = "local function same(x: number): number\n    return x\nend\n"
            .. "local alias = math."
            .. case.name
            .. "\n"
            .. (
                aot and "@aot\n" or ""
            ) .. "local function probe(" .. table.concat(
                params,
                ", "
            )
            .. "): number\n"
            .. "    return "
            .. expression
            .. "\n"
            .. "end\n"
            .. "return probe("
            .. case.args
            .. "), math."
            .. case.name
            .. "("
            .. case.args
            .. ")\n"
        local _, code = compile(source)
        local got, want = code()
        test.eq(got, want, form .. " for math." .. case.name .. (aot and " in @aot" or ""))
    end
end

function M.libraryMathFunctionsAreValues()
    for _, case in ipairs(LIBRARY_MATH) do
        local _, code = compile("local f = math." .. case.name .. "\nreturn type(f), f == math." .. case.name)
        local kind, same = code()
        test.eq(kind, "function", "math." .. case.name .. " read as a value")
        test.eq(same, true, "math." .. case.name .. " is one value")
    end
end

function M.libraryMathFunctionsCallThroughALocalAlias()
    libraryForm("alias(PLAIN)", false)
    libraryForm("alias(PLAIN)", true)
end

function M.libraryMathFunctionsTakeACallArgument()
    libraryForm("math.NAME(CALLED)", false)
    libraryForm("math.NAME(CALLED)", true)
end

function M.shadowedMathCallsRemainOrdinaryCalls()
    local parsed, code = compile(
        [[
local math = {u32 = {add = function(a: number, b: number): number return a + b + 40 end}}
return math.u32.add(1, 2)
]]
    )
    test.eq(parsed.effects and parsed.effects["stdlib.math"], nil)
    test.eq(code(), 43)
end

function M.ordinaryMathDoesNotSelectTheExtensionRuntime()
    local parsed = compile("return math.sqrt(9)")
    test.eq(parsed.effects and parsed.effects["stdlib.math"], nil)
end

function M.onlyTheFinalMathSurfaceIsInstalled()
    local names = {"lerp", "wrapangle", "dtangle", "i32", "u32", "u64", "f32", "vec2", "quat"}
    local saved = {}
    for _, name in ipairs(names) do
        saved[name] = rawget(math, name)
    end
    local prior = rawget(_G, "nupp")
    local ok, problem = pcall(function()
        rawset(_G, "nupp", {})
        assert(loadstring(stdlib.bootstrap({["stdlib.math"] = true})))()
        test.eq(rawget(nupp, "math"), nil, "the old public math table is not installed")
        test.eq(rawget(math, "wrapAngle"), nil)
        test.eq(rawget(math, "deltaAngle"), nil)
        test.eq(rawget(math, "deltaangle"), nil)
        for _, name in ipairs(names) do
            assert(math[name] ~= nil, name .. " is installed on the math table")
        end
    end)
    rawset(_G, "nupp", prior)
    for _, name in ipairs(names) do
        rawset(math, name, saved[name])
    end
    assert(ok, problem)
end

return M
