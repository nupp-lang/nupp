local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local program = require("program")
local stdlib = require("nupp.compiler.stdlib")

local HERE = require("helpers.paths").tests

local regex = require("regex")
local SAMEPATTERN = regex.compile([[same\((a[0-9])\)]])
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
    local names = {"atan2", "cosh", "deg", "frexp", "ldexp", "modf", "pow", "rad", "sinh", "tanh"}
    for _, name in ipairs(names) do
        local field = "math." .. name
        local binary = name == "ldexp" or name == "atan2" or name == "pow"
        local args = binary and "(0.5, 2)" or "(0.5)"
        for _, expression in ipairs({field .. args, field}) do
            local source = "print(" .. expression .. ")"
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
    {name = "atan", args = "1.0, -1.0"},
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
        for index = 1, case.args:count(",") + 1 do
            params[index] = "a" .. index .. ": number"
            passed[index] = "same(a" .. index .. ")"
        end
        local expression = form:gsub("NAME", case.name)
            :gsub("CALLED", table.concat(passed, ", "))
            :gsub("PLAIN", (SAMEPATTERN:replace(table.concat(passed, ", "), "${1}")))
        local source = (
            [[
local function same(x: number): number
    return x
end
local alias = math.%s
%slocal function probe(%s): number
    return %s
end
return probe(%s), math.%s(%s)
]]
        ):format(
            case.name,
            aot and "@aot\n" or "",
            table.concat(params, ", "),
            expression,
            case.args,
            case.name,
            case.args
        )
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

-- A table entry calls the function value even when the compiler would
-- replace a local alias with the direct core operation.
function M.atanKeepsTheQuadrantThroughAFunctionValue()
    for _, prefix in ipairs({"", "@aot\n"}) do
        local _, code = compile(
            prefix
            .. [[
local function verify(y: number, x: number, expected: number): nil
    local ops = {angle = math.atan}
    local direct: float = math.atan(y, x)
    local stored: float = ops.angle(y, x)
    local vector = math.vec2.angle(x, y)
    if x == 0 and y == 0 then
        assert(vector == 0 and 1 / vector > 0)
    elseif direct ~= direct then
        assert(vector ~= vector)
    else
        assert(vector == direct)
        if direct == 0 then
            assert(1 / vector == 1 / direct)
        end
    end
    if expected ~= expected then
        assert(direct ~= direct and stored ~= stored)
    elseif expected == 0 then
        assert(1 / direct == 1 / expected and 1 / stored == 1 / expected)
    else
        assert(math.abs(direct - expected) < 1e-14 and stored == direct)
    end
end
local quarter = math.pi / 4
local inf, nan = math.huge, 0.0 / 0.0
verify(1, 1, quarter)
verify(1, -1, 3 * quarter)
verify(-1, -1, -3 * quarter)
verify(-1, 1, -quarter)
verify(0.0, 0.0, 0.0)
verify(-0.0, 0.0, -0.0)
verify(0.0, -0.0, math.pi)
verify(-0.0, -0.0, -math.pi)
verify(-0.0, 1, -0.0)
verify(-0.0, -1, -math.pi)
verify(inf, inf, quarter)
verify(inf, -inf, 3 * quarter)
verify(-inf, inf, -quarter)
verify(nan, 1, nan)
verify(1, nan, nan)
local ops = {angle = math.atan}
assert(ops.angle(1) == math.atan(1))
assert(math.vec2.anglebetween(1, 0, -1, 0) == math.pi)
assert(math.vec2.signedanglebetween(1, 0, -1, 0) == -math.pi)
assert(math.vec2.anglebetween(0, 0, 1, 2) == 0)
assert(math.vec2.signedanglebetween(1, 2, 0, 0) == 0)
return true
]]
        )
        test.eq(code(), true)
    end
end

local function runNumericForms(source)
    for _, prefix in ipairs({"", "@aot\n"}) do
        local _, code = compile(prefix .. source)
        test.eq(code(), true)
    end
end

-- base-passes: math.f32 already rounds fma once and mul and add separately.
function M.fusedMultiplyAddKeepsTheBitsLostBySeparateRounding()
    runNumericForms(
        [[
local function verify(a: float32, b: float32, c: float32, fused: uint32, separate: uint32): nil
    local ops = {fma = math.f32.fma, add = math.f32.add, mul = math.f32.mul}
    assert(math.f32.tobits(math.f32.fma(a, b, c)) == fused)
    assert(math.f32.tobits(ops.fma(a, b, c)) == fused)
    assert(math.f32.tobits(math.f32.add(math.f32.mul(a, b), c)) == separate)
    assert(math.f32.tobits(ops.add(ops.mul(a, b), c)) == separate)
end
-- 4097 squared is 16785409. Rounding the product first loses the final 1.
verify(4097.0, 4097.0, -16785408.0, 0x3f800000, 0)
-- 1.5 * (1 + 2^-23) lies halfway between adjacent floats. Subtracting
-- 2^-60 tips it below halfway even though a binary64 sum loses that bit.
verify(1.5, math.f32.frombits(0x3f800001), math.f32.frombits(0xa1800000), 0x3fc00001, 0x3fc00002)
return true
]]
    )
end

-- base-passes: scalar and f32 extrema already differ on zero and NaN.
function M.scalarAndBinary32ExtremaKeepTheirOwnZeroAndNaNRules()
    runNumericForms(
        [[
local function verify(pos: float32, neg: float32, nan: float32): nil
    local scalar = {min = math.min, max = math.max}
    local narrow = {min = math.f32.min, max = math.f32.max}
    assert(1 / math.min(pos, neg) > 0 and 1 / scalar.min(pos, neg) > 0)
    assert(1 / math.max(neg, pos) < 0 and 1 / scalar.max(neg, pos) < 0)
    -- A tie keeps the first operand, including its numeric type.
    assert(math.type(math.min(0, neg)) == "integer" and math.type(scalar.min(neg, 0)) == "float")
    assert(math.type(math.max(0, neg)) == "integer" and math.type(scalar.max(neg, 0)) == "float")
    assert(1 / math.f32.min(pos, neg) < 0 and 1 / narrow.min(pos, neg) < 0)
    assert(1 / math.f32.max(neg, pos) > 0 and 1 / narrow.max(neg, pos) > 0)
    assert(math.min(1, nan) == 1 and scalar.min(1, nan) == 1)
    assert(math.max(1, nan) == 1 and scalar.max(1, nan) == 1)
    assert(math.f32.tobits(math.f32.min(1.0, nan)) == 0x7fc00000)
    assert(math.f32.tobits(narrow.min(1.0, nan)) == 0x7fc00000)
    assert(math.f32.tobits(math.f32.max(1.0, nan)) == 0x7fc00000)
    assert(math.f32.tobits(narrow.max(1.0, nan)) == 0x7fc00000)
end
verify(0.0, -0.0, math.f32.frombits(0x7fc01234))
return true
]]
    )
end

function M.extremaCompareIntegersExactlyAcrossTheBinary64PrecisionLimit()
    runNumericForms(
        [[
local function verify(low: integer, middle: float, high: integer): nil
    local ops = {min = math.min, max = math.max}
    assert(low < middle and middle < high)
    assert(low ~= middle and high ~= middle)
    assert(math.min(middle, low) == low and ops.min(middle, low) == low, "min lost low integer")
    assert(math.max(middle, high) == high and ops.max(middle, high) == high, "max lost high integer")
    assert(math.min(high, middle) == middle and ops.min(high, middle) == middle, "min lost float")
    assert(math.max(low, middle) == middle and ops.max(low, middle) == middle, "max lost float")
end
verify(9007199254740991, 9007199254740992.0, 9007199254740993)
verify(-9007199254740993, -9007199254740992.0, -9007199254740991)
return true
]]
    )
end

-- base-passes: ^ already converts both operands to float.
function M.powerConvertsBothOperandsToFloat()
    for _, prefix in ipairs({"", "@aot\n"}) do
        local _, code = compile(
            prefix
            .. [[
local function power(base: number, exponent: number): float
    return base ^ exponent
end
assert(math.type(power(2, 3)) == "float")
assert(1 / power(-0.0, 3) == -math.huge)
assert(power(9007199254740991, 1) == 9007199254740991)
assert(power(9007199254740993, 1) == 9007199254740992)
assert(power(-1, 9007199254740993) == 1)
local nan = power(-1, 0.5)
return nan ~= nan
]]
        )
        test.eq(code(), true)
    end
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
