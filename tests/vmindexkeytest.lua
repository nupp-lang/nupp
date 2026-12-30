-- Draft only: actual zero-head results stay values until indexing dispatches.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("tests.helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local program = require("tests.program")
local fs = require("nupp.compiler.fs")

local HERE = fs.absolute(assert(debug.getinfo(1, "S").source:match("^@(.*)[/\\]")))
local env = envMod.new(fs.absolute(HERE .. "/.."))

local function checked(moduleName, source)
    local path = fs.absolute(HERE .. "/" .. moduleName .. ".nupp")
    local result = parser.parse(source, path)
    test.eq(#result.errors, 0, result.errors[1] and result.errors[1].message or "syntax errors")
    local diagnostics = check.check(result, path, env, {moduleName = moduleName, strict = false})
    test.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].message or "diagnostics")

    return result, path
end

local function compile(moduleName, source)
    local result, path = checked(moduleName, source)

    return program.run(result, moduleName, path)
end

-- The core listing of what `compile` runs.
local function listed(moduleName, source)
    local result, path = checked(moduleName, source)

    return program.listing(result, moduleName, path)
end

-- Whether listed function `fn` holds a constant of `kind`.
local function holdsKind(fn, kind)
    for _, constant in ipairs(fn.constants) do
        if constant.kind == kind then
            return true
        end
    end

    return false
end

-- The language's `as` asserts a type without checking it, and the core passes a value
-- on as Lua would. Typed code checks it where the value becomes an integer in a
-- register, and a fraction stops the program there.

local M = {}

function M.numericConstantsPreserveSubtypeAndIntegerBits()
    for index, source in ipairs({
        "local first, second = 1, 1.0\nlocal positive, negative = 0.0, -0.0",
        "local second, first = 1.0, 1\nlocal negative, positive = -0.0, 0.0",
    }) do
        local integerKind, floatKind, positive, negative, firstWide, secondWide = compile(
            "nupp.fixtures.vmindexkeytest.numericConstants" .. index .. ".fragment",
            source
            .. "\n"
            .. [[
local wide, nextWide = 9007199254740992, 9007199254740993
return math.type(first), math.type(second), 1 / positive, 1 / negative, tostring(wide), tostring(nextWide)
]]
        )
        test.eq(integerKind, "integer")
        test.eq(floatKind, "float")
        test.eq(positive, math.huge)
        test.eq(negative, -math.huge)
        test.eq(firstWide, "9007199254740992")
        test.eq(secondWide, "9007199254740993")
    end
end

function M.annotatedIntegerConstantsPreserveAllBits()
    local first, second, minimum, nextMinimum, maximum = compile(
        "nupp.fixtures.vmindexkeytest.annotatedIntegerConstants.fragment",
        [[
local first: integer = 9007199254740993
local second: integer = 9007199254740995
local minimum: integer = 0x8000000000000000
local nextMinimum: integer = -9223372036854775807
local maximum: integer = 9223372036854775807
return tostring(first), tostring(second), tostring(minimum), tostring(nextMinimum), tostring(maximum)
]]
    )
    test.eq(first, "9007199254740993")
    test.eq(second, "9007199254740995")
    test.eq(minimum, "-9223372036854775808")
    test.eq(nextMinimum, "-9223372036854775807")
    test.eq(maximum, "9223372036854775807")
end

function M.signedDecimalLiteralsKeepExactValuesInEveryContext()
    local source = [[
local Probe = {}
function Probe.integer(): (string, string, string)
    local zero: integer = 0
    local exact: integer = 9007199254740993
    local maximum: integer = 9223372036854775807LL
    return tostring(zero), tostring(exact), tostring(maximum)
end
function Probe.boxed(): any
    return 9007199254740993
end
function Probe.hex(): string
    local minimum: integer = 0x8000000000000000
    return tostring(minimum)
end
function Probe.unsigned(): string
    local value: uint64 = 18446744073709551615ULL
    return tostring(value)
end
return Probe
]]
    local api = compile("nupp.fixtures.vmindexkeytest.rawDecimalConstants.fragment", source)
    -- A decimal literal past 2^53 is an integer constant, never a float one
    -- rounded to its neighbour, whether its context is typed or `any`.
    local functions = listed("nupp.fixtures.vmindexkeytest.rawDecimalConstants.fragment", source).byName
    local integer = assert(functions["Probe.integer"])
    for _, text in ipairs({"0", "9007199254740993", "9223372036854775807"}) do
        assert(program.holds(integer, "int64", text), "Probe.integer holds the integer " .. text)
    end
    assert(program.holds(assert(functions["Probe.boxed"]), "int64", "9007199254740993"), "a boxed literal is exact")
    assert(program.holds(assert(functions["Probe.hex"]), "int64", "-9223372036854775808"), "hex keeps its bits")
    for _, name in ipairs({"Probe.integer", "Probe.boxed", "Probe.hex", "Probe.unsigned"}) do
        assert(not holdsKind(functions[name], "num"), name .. " holds no float constant")
    end
    local zero, exact, maximum = api.integer()
    test.eq(zero, "0")
    test.eq(exact, "9007199254740993")
    test.eq(maximum, "9223372036854775807")
    test.eq(tostring(api.boxed()), "9007199254740993")
    test.eq(api.hex(), "-9223372036854775808")
    test.eq(tostring(api.unsigned()), "18446744073709551615")
end

function M.aZeroHeadIntegerCallReachesIndexWithNil()
    local run = compile(
        "nupp.fixtures.vmindexkeytest.aZeroHeadIntegerCallReachesIndexWithNil.fragment",
        [[
return function(): (any, number)
    local calls = 0
    local dispatcher: any = setmetatable({}, {
        __index = function(_: any, key: any): string
            calls += 1
            assert(key == nil)
            return "missing-byte"
        end,
    })
    return dispatcher[string.byte("", 1)], calls
end
]]
    )
    local value, calls = run()
    test.eq(value, "missing-byte")
    test.eq(calls, 1)
end

function M.boxedAliasesParensCastsAndCapturesKeepMissingKeys()
    local run = compile(
        "nupp.fixtures.vmindexkeytest.boxedAliasesParensCastsAndCapturesKeepMissingKeys.fragment",
        [[
return function(): (any, string)
    local first = string.byte("", 1)
    local second = first
    local third = (second as integer)
    local dispatcher: any = setmetatable({}, {
        __index = function(_: any, key: any): string
            assert(key == nil)
            return "captured-nil"
        end,
    })
    local function read(): any
        return dispatcher[third]
    end
    return read(), type(third)
end
]]
    )
    local value, kind = run()
    test.eq(value, "captured-nil")
    test.eq(kind, "nil")
end

function M.zeroHeadNumberCallsAndAliasesReachNewIndexWithNil()
    local run = compile(
        "nupp.fixtures.vmindexkeytest.zeroHeadNumberCallsAndAliasesReachNewIndexWithNil.fragment",
        [[
local function missing(): ...number
    return
end
return function(): (number, number)
    local writes = 0
    local total = 0
    local target: any = setmetatable({}, {
        __newindex = function(_: any, key: any, value: any): nil
            assert(key == nil)
            writes += 1
            total += value
        end,
    })
    target[missing()] = 17
    local key = missing()
    local alias = key
    target[alias] = 19
    return writes, total
end
]]
    )
    local writes, total = run()
    test.eq(writes, 2)
    test.eq(total, 36)
end

function M.assignmentHoldsOneObjectAndMissingKeyBeforeItsValues()
    local run = compile(
        "nupp.fixtures.vmindexkeytest.assignmentHoldsOneObjectAndMissingKeyBeforeItsValues.fragment",
        [[
return function(): (string, number, integer)
    local order = ""
    local total = 0
    local target: any = setmetatable({}, {
        __newindex = function(_: any, key: any, value: any): nil
            assert(key == nil)
            order ..= "s"
            total += value
        end,
    })
    local function object(): any
        order ..= "o"
        return target
    end
    local function key(): ...integer
        order ..= "k"
        return
    end
    local function value(): integer
        order ..= "v"
        return 23
    end
    object()[key()] = value()
    local marker = 0
    object()[key()], marker = value(), 4
    return order, total, marker
end
]]
    )
    local order, total, marker = run()
    test.eq(order, "okvsokvs")
    test.eq(total, 46)
    test.eq(marker, 4)
end

function M.realNumericProducersAndOpenCallsIndexTheSameElements()
    local source = [[
local Probe = {}
function Probe.literal(values: any): any
    return values[2.0]
end
function Probe.integer(values: any): any
    local key: integer = 3
    return values[key]
end
function Probe.loop(values: any): number
    local total = 0
    for key = 1.0, 3.0 do
        total += values[key]
    end
    return total
end
function Probe.boxedInteger(values: any, key: number): any
    return values[key]
end
function Probe.missing(values: any): any
    return values[string.byte("", 1)]
end
return Probe
]]
    local api = compile(
        "nupp.fixtures.vmindexkeytest.realNumericProducersAndOpenCallsIndexTheSameElements.fragment",
        source
    )
    -- A key keeps the kind it was written with up to the one index
    -- instruction: a float literal stays a float constant, a typed integer
    -- an integer one, and an open call's result is no constant at all.
    local functions = listed(
        "nupp.fixtures.vmindexkeytest.realNumericProducersAndOpenCallsIndexTheSameElements.fragment",
        source
    ).byName
    for _, name in ipairs({"literal", "integer", "loop", "boxedInteger"}) do
        local fn = assert(functions["Probe." .. name], "missing named function " .. name)
        test.eq(program.opcodes(fn)["GETIDX.V"], 1, name .. " indexes once")
    end
    assert(program.holds(functions["Probe.literal"], "num", "2.0"), "literal float producer")
    assert(program.holds(functions["Probe.integer"], "int64", "3"), "actual typed integer local")
    assert(program.holds(functions["Probe.loop"], "num", "1.0"), "a float numeric-for counter")
    test.eq(#functions["Probe.boxedInteger"].constants, 0, "a parameter key is no constant")
    assert(not holdsKind(assert(functions["Probe.missing"]), "num"), "open result remains a value key")
    test.eq(api.literal({10, 20, 30}), 20)
    test.eq(api.integer({10, 20, 30}), 30)
    test.eq(api.boxedInteger({10, 20, 30}, 2), 20)
    test.eq(api.loop({10, 20, 30}), 60)
end

-- Wide constants and a genuinely unsigned register must preserve their exact
-- value at the ordinary table boundary, rather than request signed conversion.
function M.wideLiteralAndUnsignedProducerKeysKeepTheirExactValues()
    local source = [[
local Probe = {}
function Probe.wideKeys(): (string, string, string, number)
    local writes = 0
    local dispatcher: any = setmetatable({}, {
        __index = function(_: any, key: any): string
            if key == 18446744073709551615ULL then
                return "unsigned-max"
            elseif key == 9223372036854775807LL then
                return "signed-max"
            end
            return "wrong-key"
        end,
        __newindex = function(_: any, key: any, value: any): nil
            assert(key == 18446744073709551615ULL or key == 9223372036854775807LL)
            assert(value == "stored")
            writes += 1
        end,
    })
    dispatcher[18446744073709551615ULL] = "stored"
    dispatcher[9223372036854775807LL] = "stored"
    return dispatcher[18446744073709551615ULL],
        dispatcher[9223372036854775807LL],
        dispatcher[18446744073709551615ULL & 18446744073709551615ULL],
        writes
end
return Probe
]]
    local api = compile(
        "nupp.fixtures.vmindexkeytest.wideLiteralAndUnsignedProducerKeysKeepTheirExactValues.fragment",
        source
    )
    -- Both keys are integer constants holding their exact bits: the unsigned
    -- maximum is every bit set, which reads -1 as int64, and neither is a
    -- float constant.
    local fn = assert(
        listed(
            "nupp.fixtures.vmindexkeytest.wideLiteralAndUnsignedProducerKeysKeepTheirExactValues.fragment",
            source
        ).byName["Probe.wideKeys"],
        "named wide key producer"
    )
    assert(program.holds(fn, "int64", "-1"), "the unsigned maximum keeps every bit")
    assert(program.holds(fn, "int64", "9223372036854775807"), "the signed maximum is exact")
    assert(not holdsKind(fn, "num"), "wide keys are not floats")
    local unsigned, signed, produced, writes = api.wideKeys()
    test.eq(unsigned, "unsigned-max")
    test.eq(signed, "signed-max")
    test.eq(produced, "unsigned-max")
    test.eq(writes, 2)
end

function M.signedWideArithmeticIsExact()
    local source = [[
return function(): (boolean, string, string, string, string, boolean, boolean, boolean, boolean)
    local largest: integer = 9223372036854775807
    local one: integer = 1
    local small: integer = 7
    local other: integer = 3
    local fits = pcall(function(): integer
        return largest + one
    end)
    return fits, tostring(largest - one), tostring(small & other),
        tostring(small | other), tostring(small ~ other),
        small > other, small >= other, small < other, small <= other
end
]]
    local run = compile("nupp.fixtures.vmindexkeytest.signedNativeArithmetic.fragment", source)
    -- Every number the function holds is an exact integer: none went through a float.
    local exact = true
    for _, fn in ipairs(listed("nupp.fixtures.vmindexkeytest.signedNativeArithmetic.fragment", source).functions) do
        exact = exact and not holdsKind(fn, "num")
    end
    test(exact)
    local fits, difference, both, either, exclusive, greater, atLeast, less, atMost = run()
    test.eq(fits, false, "a sum past the largest integer stops")
    test.eq(difference, "9223372036854775806")
    test.eq(both, "3")
    test.eq(either, "7")
    test.eq(exclusive, "4")
    test.eq(greater, true)
    test.eq(atLeast, true)
    test.eq(less, false)
    test.eq(atMost, false)
end

function M.signedWideConversionsPreserveEvaluationOrderAndFractionalComparisons()
    local run = compile(
        "nupp.fixtures.vmindexkeytest.signedNativeConversions.fragment",
        [[
return function(): (string, boolean, boolean, boolean)
    local events = ""
    local function left(): integer
        events ..= "L"
        return (1.5 as any) as integer
    end
    local function right(): integer
        events ..= "R"
        return 1
    end
    local ok = pcall(function(): integer
        return left() + right()
    end)
    local a: any = 1.5
    local b: any = 1.25
    return events, ok, (a as integer) < (b as integer), (a as integer) >= (b as integer)
end
]]
    )
    local events, ok, less, atLeast = run()
    -- `left` answers in a register, so its fraction stops the program there.
    test.eq(events, "L")
    test.eq(ok, false)
    test.eq(less, false)
    test.eq(atLeast, true)
end

function M.signedWideOperandsSnapshotBeforeTheRightSideWrites()
    local sum, greater = compile(
        "nupp.fixtures.vmindexkeytest.signedNativeSnapshot.fragment",
        [[
local number: integer = 7
local sum = number + do
    number = 2
    yield 3
end
local greater = number > do
    number = 9
    yield 3
end
return sum, greater
]]
    )
    test.eq(sum, 10)
    test.eq(greater, false)
end

function M.signedWideNativeBoundariesKeepExactBitsAndNaNComparisons()
    local first, second, unsigned, less, atLeast = compile(
        "nupp.fixtures.vmindexkeytest.signedNativeBoundaries.fragment",
        [[
local large: integer = 9007199254740993
local small: integer = 2
local inline: integer = 140737488355327
local one: integer = 1
local nan: any = 0 / 0
return tostring(large + small), tostring(inline + one),
    tostring((18446744073709551615ULL as integer) + 0LL),
    (nan as integer) < 0LL, (nan as integer) >= 0LL
]]
    )
    test.eq(first, "9007199254740995")
    test.eq(second, "140737488355328")
    test.eq(unsigned, "-1")
    test.eq(less, false)
    test.eq(atLeast, false)
end

function M.signedWideValueOperandsRetainNumericStringErrors()
    local sum, both = compile(
        "nupp.fixtures.vmindexkeytest.signedNativeStrings.fragment",
        [[
local first: any = "123"
local second: any = "7"
local sum = pcall(function(): integer
    return (first as integer) + 4LL
end)
local both = pcall(function(): integer
    return (second as integer) & 3LL
end)
return sum, both
]]
    )
    test.eq(sum, false)
    test.eq(both, false)
end

function M.signedWideValueOrderingKeepsExactIntegersFractionsAndNaN()
    local source = [[
local large: any = 9007199254740993LL
local rounded: any = 9007199254740992.0
local first: any = 1.5
local second: any = 1.25
local nan: any = 0 / 0
return (large as integer) > (rounded as integer),
    (first as integer) <= (second as integer),
    (nan as integer) < 0LL, (nan as integer) >= 0LL
]]
    local greater, fractional, nanLess, nanAtMost = compile(
        "nupp.fixtures.vmindexkeytest.numericOrdering.fragment",
        source
    )
    test.eq(greater, true)
    test.eq(fractional, false)
    test.eq(nanLess, false)
    test.eq(nanAtMost, false)
end

function M.signedWideOrderingRejectsStringsAndMetamethods()
    local strings, objects, calls = compile(
        "nupp.fixtures.vmindexkeytest.numericOrderingRefusals.fragment",
        [[
local first: any = "2"
local second: any = "3"
local calls = 0
local object: any = setmetatable({}, {
    __lt = function(): boolean
        calls += 1
        return true
    end
})
local strings = pcall(function(): boolean
    return (first as integer) < (second as integer)
end)
local objects = pcall(function(): boolean
    return (object as integer) < (object as integer)
end)
return strings, objects, calls
]]
    )
    -- Lua orders two strings, and an operand's __lt answers for it.
    test.eq(strings, true)
    test.eq(objects, true)
    test.eq(calls, 1)
end

function M.signedLiteralOperandsKeepExactBits()
    local source = [[
local Probe = {}
function Probe.add(value: integer): integer return value + 1 end
function Probe.left(value: integer): integer return (1LL) + value end
function Probe.subtract(value: integer): integer return value - 1LL end
function Probe.band(value: integer): integer return value & 3LL end
function Probe.bor(value: integer): integer return value | 8LL end
function Probe.bxor(value: integer): integer return value ~ 3LL end
function Probe.boundaries(): (string, boolean, string)
    local zero: integer = 0
    local largest: integer = 9223372036854775807LL
    local fits = pcall(function(): integer
        return largest + 1LL
    end)
    return tostring(zero + 9007199254740993LL), fits, tostring(0LL - largest - 1LL)
end
return Probe
]]
    local api = compile("nupp.fixtures.vmindexkeytest.signedLiteralHints.fragment", source)
    local functions = listed("nupp.fixtures.vmindexkeytest.signedLiteralHints.fragment", source).byName
    local expected = {add = "1", left = "1", subtract = "1", band = "3", bor = "8", bxor = "3"}
    for name, literal in pairs(expected) do
        local fn = assert(functions["Probe." .. name], "missing named function " .. name)
        test.eq(#fn.constants, 1, name .. " holds its literal alone")
        assert(program.holds(fn, "int64", literal), name .. " literal is an exact integer")
        test.eq(program.opcodes(fn).KINT, 1, name .. " loads it once")
    end
    test.eq(api.add(7), 8)
    test.eq(pcall(api.add, 1.5), false)
    test.eq(pcall(api.add, "7"), false)
    test.eq(api.left(7), 8)
    test.eq(api.subtract(7), 6)
    test.eq(api.band(7), 3)
    test.eq(api.bor(7), 15)
    test.eq(api.bxor(7), 4)
    local exact, fits, minimum = api.boundaries()
    test.eq(exact, "9007199254740993")
    test.eq(fits, false)
    test.eq(minimum, "-9223372036854775808")
end

function M.signedLiteralsKeepHexUnsignedAndValueFallbacks()
    local source = [[
local Probe = {}
function Probe.hex(value: integer): integer return value + 0x1LL end
function Probe.oversizedHex(value: integer): integer return value + 0x10000000000000001LL end
function Probe.boxed(): any return 9007199254740993LL end
function Probe.unsigned(): string
    local value: uint64 = 18446744073709551615ULL
    local sum: uint64 = value + 1ULL
    return tostring(sum)
end
function Probe.cast(value: integer): integer return value + ((1.5 as any) as integer) end
return Probe
]]
    local api = compile("nupp.fixtures.vmindexkeytest.signedLiteralFallbacks.fragment", source)
    -- A hex literal wraps to its low 64 bits and a boxed one is exact, both
    -- integer constants; the float a cast asserts to be an integer stays the
    -- float it is, and the sum stops where it would be given as an integer.
    local functions = listed("nupp.fixtures.vmindexkeytest.signedLiteralFallbacks.fragment", source).byName
    assert(program.holds(assert(functions["Probe.hex"]), "int64", "1"), "a hex literal is an integer")
    assert(program.holds(assert(functions["Probe.oversizedHex"]), "int64", "1"), "an oversized one wraps")
    assert(program.holds(assert(functions["Probe.boxed"]), "int64", "9007199254740993"), "a boxed one is exact")
    assert(program.holds(assert(functions["Probe.cast"]), "num", "1.5"), "a cast converts nothing")
    test.eq(api.hex(7), 8)
    test.eq(api.oversizedHex(7), 8)
    test.eq(tostring(api.boxed()), "9007199254740993")
    test.eq(api.unsigned(), "0")
    test.eq(pcall(api.cast, 7), false)
end

function M.signedLiteralHintsPreserveOperandEffectsAndSnapshots()
    local events, sum, reverse, shifted = compile(
        "nupp.fixtures.vmindexkeytest.signedLiteralHintOrder.fragment",
        [[
local events = ""
local current: integer = 7
local function left(): integer
    events ..= "L"
    return current
end
local function right(): integer
    events ..= "R"
    current = 20
    return 3
end
local sum = left() + right()
local reverse = 1LL + right()
local shifted = current + do
    events ..= "D"
    current = 100
    yield 2LL
end
return events, sum, reverse, shifted
]]
    )
    test.eq(events, "LRRD")
    test.eq(sum, 10)
    test.eq(reverse, 4)
    test.eq(shifted, 22)
end

function M.signedLiteralHintsPreserveCheckedFailureOrder()
    local events, fractional, missing, text = compile(
        "nupp.fixtures.vmindexkeytest.signedLiteralHintErrors.fragment",
        [[
local events = ""
local function bad(): integer
    events ..= "L"
    return (1.5 as any) as integer
end
local function right(): integer
    events ..= "R"
    return 1
end
local fractional = pcall(function(): integer return bad() + right() end)
local empty: any = nil
local missing = pcall(function(): integer return (empty as integer) + 1LL end)
local word: any = "7"
local text = pcall(function(): integer return 1LL + (word as integer) end)
return events, fractional, missing, text
]]
    )
    test.eq(events, "L")
    test.eq(fractional, false)
    test.eq(missing, false)
    test.eq(text, false)
end

return M
