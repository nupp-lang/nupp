local testAssert = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local program = require("program")
local fixed = require("nupp.compiler.types.fixedwidth")
local types = require("nupp.compiler.types")
local test = require("assert")

local HERE = require("helpers.paths").tests

if os.getenv("NUPP_TEST_FIXED_SOURCE") == "1" then
    local root = assert(envMod.compilerRoot())
    local project = require("nupp.tools.vm.project")
    local env = envMod.new(root, {config = project.manifest(root .. "/nupp.lua"), cache = false})
    local compile = require("nupp.tools.cli.compile")
    local loadImage = assert(rawget(_G, "__nupp_load_image"))
    fixed = loadImage(assert(compile.image(root .. "/src/nupp/compiler/types/fixedwidth.nupp", env)))()
end

-- One environment for the whole suite.
--
-- Every case checks against an environment built exactly this way, and
-- building one means checking the prelude from source. Per case that was
-- most of what this suite cost; the cases share it the way the other
-- checker suites do.
local sharedEnv = envMod.new(HERE .. "/..")

local function library()
    local mathLibrary = {}
    require("nupp.compiler.runtime.math").install(mathLibrary)

    return mathLibrary
end

-- Checks and runs a fragment, answering what it returns.
local function run(source, name)
    local result = parser.parse(source, name)
    testAssert.eq(#result.errors, 0, "syntax")
    local diagnostics = check.check(result, name, sharedEnv)
    local messages = {}
    for _, diagnostic in ipairs(diagnostics) do
        messages[#messages + 1] = tostring(diagnostic.line) .. ": " .. diagnostic.msg
    end
    testAssert.eq(#diagnostics, 0, table.concat(messages, "; "))

    return program.run(result, (name:gsub("%.nupp$", "")))
end

local M = {}
local checkedTree

local function diagnosticsFor(source)
    local result = parser.parse(source, "fixed-width-diagnostic.nupp")
    testAssert.eq(#result.errors, 0, "diagnostic syntax")
    return check.check(result, "fixed-width-diagnostic.nupp", sharedEnv)
end

local function errorCodes(source)
    local codes = {}
    for _, diagnostic in ipairs(diagnosticsFor(source)) do
        if diagnostic.severity == "error" then
            codes[#codes + 1] = diagnostic.code
        end
    end

    return table.concat(codes, ",")
end

function M.surfaceHasFixedStaticResults()
    local source = [[
local si: int32 = math.i32.wrap(0x7fffffff) * 2
local ui: uint32 = math.u32.wrap(0xffffffff) + 1
local quotient: uint32 = math.u32.div(17, 5)
local remainder: uint32 = math.u32.mod(17, 5)
local shifted: uint32 = math.u32.wrap(0x80000000) >> 31
local compared: boolean = math.u32.wrap(0xffffffff) < 0
local rounded: float32 = math.f32.fma(1.0, 2.0, 3.0)
local exponential: float32 = math.f32.exp(-1.0)
local floatBits: uint32 = math.f32.tobits(rounded)
local halfBits: uint32 = math.f32.tof16bits(rounded)
local widened: float32 = math.f32.fromf16bits(halfBits)
return si, ui, quotient, remainder, shifted, compared, rounded, exponential, floatBits, halfBits, widened
]]
    local result = parser.parse(source, "fixed-width.nupp")
    testAssert.eq(#result.errors, 0, "parse errors")
    local diagnostics = check.check(result, "fixed-width.nupp", sharedEnv)
    for _, diagnostic in ipairs(diagnostics) do
        if diagnostic.severity == "error" then
            error(diagnostic.code .. ": " .. diagnostic.msg, 2)
        end
    end
end

function M.valueRefinementsRequireEstablishment()
    testAssert.eq(
        errorCodes(
            [[
local input: number = 0.1
local exact: float32 = 0.5
local decimal: float32 = 0.1
local claimed = input as float32
local copied: float32 = claimed
local function returnsFloat(): float32
    return input
end
return exact, decimal, copied, returnsFloat
]]
        ),
        "NUPP2011,NUPP2011,NUPP2011",
        "unestablished values"
    )

    checkedTree(
        [[
local input: number = 0.1
local f: float32 = math.f32.narrow(input)
local i: int32 = math.i32.wrap(2147483648)
local u: uint32 = math.u32.wrap(-1)
local wide: number = f + f
return f, i, u, wide
]]
    )
end

function M.switchesPreserveEstablishmentSharedByEveryExpressionArm()
    checkedTree(
        [[
local function select(choice: boolean): uint32
    local selected: uint32 = switch choice do
        case true -> 1
        case false -> 2
    end
    return selected
end
return select
]]
    )

    testAssert.eq(
        errorCodes(
            [[
local function select(choice: boolean, input: number): uint32
    local selected: uint32 = switch choice do
        case true -> 1
        case false -> input as uint32
    end
    return selected
end
return select
]]
        ),
        "NUPP2011,NUPP2011",
        "one unestablished switch arm"
    )
end

function M.storageOnlyWidthsStayAtPhysicalBoundaries()
    testAssert.eq(
        errorCodes(
            [[
local record Bad
    byte: uint8
end
local function bad(value: int16): uint8
    local slot: int8 = 1
    return slot
end
return Bad, bad
]]
        ),
        "NUPP2012,NUPP2012,NUPP2012,NUPP2012",
        "storage-only value positions"
    )

    checkedTree(
        [[
local span = require("bytes.span")
local struct Bytes
    signed: int8
    unsigned: uint16
    value: float32
end
cdef function byte_identity(value: uint8): int8
local function read(values: span.Span<uint8>, bytes: Bytes, input: number): (uint32, int32)
    bytes.signed = input
    bytes.unsigned = input
    bytes.value = input
    local signed: int32 = bytes.signed
    local unsigned: uint32 = values[1]
    return unsigned, byte_identity(input)
end
return read
]]
    )
end

function M.storageOnlyWidthsCannotHideBehindWritableShapeMembers()
    local field = types.shape({{name = "value", read = types.number, write = types.uint8}})
    testAssert.eq(fixed.storageOnlyValue(field), types.uint8)

    local indexer = types.shape({}, {
        readKey = types.string,
        readValue = types.number,
        writeKey = types.string,
        writeValue = types.int16
    })
    testAssert.eq(fixed.storageOnlyValue(indexer), types.int16)
end

function M.storageOnlyWalkHandlesCyclesAndFreshNominalMembers()
    local owner = types.nominal("RecursiveWidths", "record")
    owner.fieldOrder = {"self"}
    owner.byname.self = owner
    testAssert.eq(fixed.storageOnlyValue(owner), nil)
    owner.fieldOrder[2] = "value"
    owner.byname.value = types.uint8
    testAssert.eq(fixed.storageOnlyValue(owner), types.uint8)
    owner.byname.value = types.number
    testAssert.eq(fixed.storageOnlyValue(owner), nil)
end

function M.storageOnlyWalkPreservesDepthFirstFieldAndIndexerOrder()
    local first = types.nominal("FirstWidth", "record")
    first.fieldOrder = {"value"}
    first.byname.value = types.uint8
    local second = types.nominal("SecondWidth", "record")
    second.fieldOrder = {"value"}
    second.byname.value = types.int16
    local outer = types.nominal("OrderedWidths", "record")
    outer.fieldOrder = {"first", "second"}
    outer.byname.first, outer.byname.second = first, second
    testAssert.eq(fixed.storageOnlyValue(outer), types.uint8)
    testAssert.eq(fixed.storageOnlyValue(outer, {[first.id] = true}), types.int16)
    local field = types.shape({{name = "value", read = first, write = second}}, {
        readKey = types.string,
        readValue = types.uint16,
        writeKey = types.string,
        writeValue = types.int8
    })
    testAssert.eq(fixed.storageOnlyValue(field), types.uint8)
    testAssert.eq(fixed.storageOnlyValue(field, {[first.id] = true}), types.int16)
    testAssert.eq(fixed.storageOnlyValue(field, {[first.id] = true, [second.id] = true}), types.uint16)
    testAssert.eq(fixed.storageOnlyValue(types.func({types.array(first)}, {second})), types.uint8)
    testAssert.eq(fixed.storageOnlyValue(types.func({types.number}, {second})), types.int16)
    testAssert.eq(fixed.storageOnlyValue(types.tuple({first, second})), types.uint8)
    local map = types.map(types.string, first)
    map.writeValue = second
    testAssert.eq(fixed.storageOnlyValue(map), types.uint8)
    testAssert.eq(fixed.storageOnlyValue(map, {[first.id] = true}), types.int16)
end

function M.storageOnlyWalkHandlesDeepNominalChains()
    local nextType = types.uint8
    for index = 1, 1500 do
        local owner = types.nominal("DeepWidth" .. index, "record")
        owner.fieldOrder = {"value"}
        owner.byname.value = nextType
        nextType = owner
    end
    testAssert.eq(fixed.storageOnlyValue(nextType), types.uint8)
end

function M.recordFactsDoNotSurviveGradualErasure()
    testAssert.eq(
        errorCodes(
            [[
local record Reading
    value: float32
end
local function bad(reading: Reading): float32
    local erased: any = reading
    local forged = erased as Reading
    return forged.value
end
return bad
]]
        ),
        "NUPP2011",
        "erased record trust"
    )

    checkedTree(
        [[
local record Reading
    value: float32
end
local function keep(reading: Reading): float32
    reading.value = math.f32.narrow(0.1)
    return reading.value
end
return keep
]]
    )
end

function M.foreignCallableAssertionsDoNotEstablishResults()
    testAssert.eq(
        errorCodes(
            [[
local raw: any = function(): number return 0.1 end
local claimed = raw as function(): float32
local value: float32 = claimed()
return value
]]
        ),
        "NUPP2011",
        "erased callable result"
    )
end

function M.contextualFunctionResultsConsumeFacts()
    testAssert.eq(
        errorCodes(
            [[
local input: number = 0.1
local f: function(): float32 = || -> input as float32
local value: float32 = f()
return value
]]
        ),
        "NUPP2011",
        "contextual short function result"
    )

    testAssert.eq(
        errorCodes(
            [[
local input: number = 0.1
local f: function(): float32 = function()
    return input as float32
end
local value: float32 = f()
return value
]]
        ),
        "NUPP2011",
        "contextual function result"
    )
end

function M.logicalValuesKeepOnlyProvedSelectedWidths()
    checkedTree(
        [[
local function choose(flag: boolean, value: uint32, other: uint32): (uint32, uint32, uint32, uint32)
    return flag and value or 0, flag and 0 or other, (flag and value or other) or 0, flag and 1 or 0
end
return choose
]]
    )
    testAssert.eq(
        errorCodes(
            [[
local function choose(flag: boolean, value: number): uint32
    return flag and (value as uint32) or 0
end
return choose
]]
        ),
        "NUPP2011",
        "logical selection cannot establish an erased cast"
    )
    testAssert.eq(
        errorCodes(
            [[
local function choose(flag: boolean, value: uint32, other: number): uint32
    return flag and value or (other as uint32)
end
return choose
]]
        ),
        "NUPP2011",
        "the fallback also needs a width proof"
    )
end

function M.fixedWidthFactsFollowEveryCallResult()
    checkedTree(
        [[
local function pair(): (float32, uint32)
    return 0.5, 7
end
local a: float32, b: uint32 = pair()
a, b = pair()
local function forward(): (float32, uint32)
    return pair()
end
return a, b, forward
]]
    )
end

function M.assignmentKeepsAFixedWidthValueEstablished()
    -- Assigning narrows the destination, and a narrowed binding shadows its
    -- declaration. The shadow has to carry the establishment fact, or a
    -- fixed-width local would stop being usable as one the moment anything
    -- wrote to it -- which is every accumulator in an iterative kernel.
    checkedTree(
        [[
local function step(v: number): (float32, int32)
    local x: float32 = 0.0
    x = math.f32.narrow(v)
    x = math.f32.mul(x, x)
    local n: int32 = 0
    while n < 4 do
        n = n + 1
        x = math.f32.add(x, x)
    end
    return x, n
end
return step
]]
    )
end

function M.assignmentDoesNotInventEstablishment()
    -- The other half of the same rule: carrying the fact must not become
    -- carrying it regardless of what was assigned.
    testAssert.eq(
        errorCodes(
            [[
local input: number = 0.1
local x: float32 = 0.0
x = input as float32
local y: float32 = math.f32.mul(x, x)
return y
]]
        ),
        "NUPP2011,NUPP2011,NUPP2011",
        "an erased assertion still establishes nothing"
    )
end

function M.conversionsReturnUnboxedLuaNumbers()
    local m = library()
    testAssert.eq(m.i32.wrap(2147483648), -2147483648)
    testAssert.eq(m.u32.wrap(-1), 4294967295)
    testAssert.eq(type(m.f32.narrow(0.1)), "number")
    testAssert.eq(type(m.i32.wrap(1)), "number")
    testAssert.eq(type(m.u32.wrap(1)), "number")
end

function M.binary32BitsZerosAndNaNsAreCanonical()
    local f = library().f32
    testAssert.eq(f.tobits(f.frombits(0)), 0, "+0")
    testAssert.eq(f.tobits(f.frombits(0x80000000)), 0x80000000, "-0")
    testAssert.eq(f.tobits(f.frombits(0x7f800000)), 0x7f800000, "+infinity")
    testAssert.eq(f.tobits(f.frombits(0xff800000)), 0xff800000, "-infinity")
    for _, bits in ipairs({0x7f800001, 0x7fc01234, 0xff800001, 0xffffffff}) do
        testAssert.eq(f.tobits(f.frombits(bits)), 0x7fc00000, "canonical NaN")
    end
    testAssert.eq(f.tobits(f.min(f.frombits(0), f.frombits(0x80000000))), 0x80000000, "min chooses negative zero")
    testAssert.eq(f.tobits(f.max(f.frombits(0), f.frombits(0x80000000))), 0, "max chooses positive zero")
end

local function withFloatOracle(fn)
    if package.config:sub(1, 1) == "\\" then
        test.suite.skip("the C oracle fixture is POSIX-only")
    end
    local probe = os.execute("cc --version >/dev/null 2>&1")
    if probe ~= 0 and probe ~= true then
        test.suite.skip("cc is unavailable")
    end
    local base = os.tmpname()
    os.remove(base)
    local darwin = (require("nupp.compiler.targetlayout").hostKey() or ""):find("apple-darwin", 1, true) ~= nil
    local source, output = base .. ".c", base .. (darwin and ".dylib" or ".so")
    local file = assert(io.open(source, "wb"))
    file:write(
        [[
#include <math.h>
#include <stdint.h>
typedef union { float f; uint32_t u; } F;
static uint32_t canon(uint32_t u) {
  return ((u & 0x7f800000u) == 0x7f800000u && (u & 0x007fffffu))
    ? 0x7fc00000u : u;
}
static float value(uint32_t u) { F x; x.u = canon(u); return x.f; }
static uint32_t bits(float f) { F x; x.f = f; return canon(x.u); }
uint32_t oracle_round(double a) { return bits((float)a); }
uint32_t oracle_add(uint32_t a, uint32_t b) { return bits(value(a) + value(b)); }
uint32_t oracle_sub(uint32_t a, uint32_t b) { return bits(value(a) - value(b)); }
uint32_t oracle_mul(uint32_t a, uint32_t b) { return bits(value(a) * value(b)); }
uint32_t oracle_div(uint32_t a, uint32_t b) { return bits(value(a) / value(b)); }
uint32_t oracle_sqrt(uint32_t a) { return bits(sqrtf(value(a))); }
uint32_t oracle_fma(uint32_t a, uint32_t b, uint32_t c) {
  return bits(fmaf(value(a), value(b), value(c)));
}
]]
    )
    file:close()
    local shared = darwin and "-dynamiclib" or "-shared -fPIC"
    local command = (
        "cc -std=c11 -O2 -fno-fast-math -ffp-contract=off %s -o '%s' '%s' -lm"
    ):format(shared, output, source)
    local compiled = os.execute(command)
    if compiled ~= 0 and compiled ~= true then
        os.remove(source);
        test.suite.skip("the C binary32 oracle did not compile")
    end
    local from = (" from %q"):format(output)
    local oracle = run(
        table.concat(
            {
                "cdef function oracle_round(a: float64): uint32" .. from,
                "cdef function oracle_add(a: uint32, b: uint32): uint32" .. from,
                "cdef function oracle_sub(a: uint32, b: uint32): uint32" .. from,
                "cdef function oracle_mul(a: uint32, b: uint32): uint32" .. from,
                "cdef function oracle_div(a: uint32, b: uint32): uint32" .. from,
                "cdef function oracle_sqrt(a: uint32): uint32" .. from,
                "cdef function oracle_fma(a: uint32, b: uint32, c: uint32): uint32" .. from,
                "return {",
                "    oracle_round = oracle_round, oracle_add = oracle_add, oracle_sub = oracle_sub,",
                "    oracle_mul = oracle_mul, oracle_div = oracle_div, oracle_sqrt = oracle_sqrt,",
                "    oracle_fma = oracle_fma",
                "}",
            },
            "\n"
        ),
        "float-oracle.nupp"
    )
    local ok, failure = pcall(fn, oracle)
    oracle = nil
    collectgarbage()
    os.remove(source);
    os.remove(output)
    if not ok then
        error(failure, 0)
    end
end

function M.binary32OperationsMatchAnIndependentCOracle()
    withFloatOracle(function(oracle)
        local f = library().f32
        local edges = {
            0,
            0x80000000,
            1,
            0x80000001,
            0x007fffff,
            0x00800000,
            0x3f000000,
            0x3f800000,
            0x7f7fffff,
            0x7f800000,
            0x7f800001,
            0x7fc00000,
            0xff7fffff,
            0xff800000,
        }

        local function number(bits)
            return f.frombits(bits)
        end

        local function expected(name, ...)
            return tonumber(oracle[name](...))
        end

        for _, a in ipairs(edges) do
            testAssert.eq(f.tobits(f.sqrt(number(a))), expected("oracle_sqrt", a), ("sqrt %08x"):format(a))
            for _, b in ipairs(edges) do
                for _, operation in ipairs({"add", "sub", "mul", "div"}) do
                    testAssert.eq(
                        f.tobits(f[operation](number(a), number(b))),
                        expected("oracle_" .. operation, a, b),
                        ("%s %08x %08x"):format(operation, a, b)
                    )
                end
            end
        end
        -- Values on both sides of binary32 input-rounding halfway boundaries.
        for _, value in ipairs({
            1 + 2 ^ -24 - 2 ^ -54,
            1 + 2 ^ -24,
            1 + 2 ^ -24 + 2 ^ -54,
            -(1 + 2 ^ -24 - 2 ^ -54),
            -(1 + 2 ^ -24),
            -(1 + 2 ^ -24 + 2 ^ -54),
        }) do
            testAssert.eq(f.tobits(f.round(value)), expected("oracle_round", value), "input halfway rounding")
        end
        math.randomseed(0x32f00d)

        local function randomBits()
            return math.random(0, 0xffff) * 65536 + math.random(0, 0xffff)
        end

        for _ = 1, 50000 do
            local a, b, c = randomBits(), randomBits(), randomBits()
            testAssert.eq(
                f.tobits(f.fma(number(a), number(b), number(c))),
                expected("oracle_fma", a, b, c),
                ("fma %08x %08x %08x"):format(a, b, c)
            )
        end
    end)
end

checkedTree = function(source)
    local result = parser.parse(source, "fixed-intrinsic.nupp")
    testAssert.eq(#result.errors, 0, "intrinsic syntax")
    local diagnostics = check.check(result, "fixed-intrinsic.nupp", sharedEnv)
    for _, diagnostic in ipairs(diagnostics) do
        if diagnostic.severity == "error" then
            error(diagnostic.code .. ": " .. diagnostic.msg, 2)
        end
    end

    return result
end

local function callsIn(result)
    local cst = require("nupp.compiler.syntax.cst")
    local calls = {}

    local function walk(node)
        if not node or cst.isToken(node) then
            return
        end
        if node.kind == "call" then
            calls[#calls + 1] = node
        end
        for _, child in ipairs(node) do
            walk(child)
        end
    end

    walk(result.root)

    return calls
end

function M.releasedScalarCallsKeepTheirTypesAndCanonicalAliases()
    local result = checkedTree(
        [[
local i32 = math.i32
local add = i32.add
local a: int32 = add(math.i32.wrap(2147483647), 1)
local b: uint32 = math.u32.mul(math.u32.wrap(4294967295), 2)
local c: int32 = math.i32.shiftrightarithmetic(a, -1)
local d: uint32 = math.u32.shiftrightlogical(b, 32)
local same: boolean = math.i32.lessorequal(a, c)
local word: uint64 = math.u64.andbits(0xffffffffffffffffULL, 0xffULL)
local difference: uint64 = math.u64.sub(word, 1ULL)
local math = {i32 = {add = function(x: integer, y: integer): integer return x + y end}}
local plain = math.i32.add(1, 2)
return a, b, c, d, same, difference, plain
]]
    )
    local calls = callsIn(result)
    local identities = {}
    for _, call in ipairs(calls) do
        if call.scalarIntrinsic then
            identities[call.scalarIntrinsic] = true
        end
    end
    for _, identity in ipairs({
        "i32.add",
        "u32.mul",
        "i32.shiftRightArithmetic",
        "u32.shiftRightLogical",
        "i32.lessOrEqual",
        "u64.andBits",
        "u64.sub"
    }) do
        assert(identities[identity], identity)
    end
    assert(not calls[#calls].scalarIntrinsic, "shadowed math remains ordinary code")
end

function M.releasedScalarFallbackAndFolderAgreeOnWrappingAndShiftCounts()
    local m = library()
    local folder = require("nupp.compiler.scalarintrinsics")
    local cases = {
        {"i32", "add", 2147483647, 1, -2147483648},
        {"i32", "sub", -2147483648, 1, 2147483647},
        {"i32", "mul", 2147483647, 2147483647, 1},
        {"u32", "mul", 4294967295, 4294967295, 1},
        {"i32", "andbits", -1, 0x80000000, -2147483648},
        {"u32", "orbits", 0x80000000, 1, 2147483649},
        {"i32", "xorbits", -1, 0x80000000, 2147483647},
        {"i32", "notbits", 0, nil, -1},
        {"u32", "notbits", 0, nil, 4294967295},
        {"i32", "shiftleft", 1, 31, -2147483648},
        {"u32", "shiftleft", 1, 32, 1},
        {"i32", "shiftrightarithmetic", -8, 1, -4},
        {"i32", "shiftrightarithmetic", -8, -1, -1},
        {"u32", "shiftrightlogical", 0x80000000, 31, 1},
        {"u32", "shiftrightlogical", 0x80000000, 32, 2147483648},
        {"i32", "rotateleft", 1, -1, -2147483648},
        {"u32", "rotateright", 1, 32, 1},
        {"i32", "lessthan", -1, 1, true},
        {"u32", "lessorequal", 4294967295, 1, false},
        {"u32", "div", 17, 0, 0},
        {"u32", "mod", 17, 0, 0},
    }
    for _, row in ipairs(cases) do
        local identity = assert(folder.forPath("math." .. row[1] .. "." .. row[2]))
        testAssert.eq(m[row[1]][row[2]](row[3], row[4]), row[5], identity .. " runtime")
        testAssert.eq(folder.fold(identity, {row[3], row[4]}), row[5], identity .. " fold")
    end
end

function M.lowercaseScalarFunctionsKeepIdentityAliasingAndLocalShadows()
    local result = checkedTree(
        [[
local shift = math.u32.rotateleft
local value = shift(0x80000000, 1)
local math = {u32 = {rotateleft = function(value: number, count: integer): number return value + count end}}
local ordinary = math.u32.rotateleft(2, 3)
return value, ordinary
]]
    )
    local calls = callsIn(result)
    testAssert.eq(calls[1].scalarIntrinsic, "u32.rotateLeft")
    assert(not calls[2].scalarIntrinsic, "a local shadow remains ordinary code")
    local value, ordinary = program.run(result, "fixed-lowercase-intrinsic")
    testAssert.eq(value, 1)
    testAssert.eq(ordinary, 5)
end

function M.lowercaseMathNamespaceFunctionsRetainRuntimeHandles()
    local m = library()
    testAssert.eq(m.u32.rotateLeft, nil)
    testAssert.eq(m.f32.fromBits, nil)
    testAssert.eq(m.wrapAngle, nil)
    testAssert.eq(m.deltaangle, nil)
    testAssert.eq(m.u32.rotateleft(0x80000000, 1), 1)
    testAssert.eq(m.f32.frombits(0x3f800000), 1)
    testAssert.eq(m.vec2.lengthsquared(3, 4), 25)
    testAssert.eq(type(m.wrapangle), "function")
    testAssert.eq(type(m.dtangle), "function")
end

function M.wrapsAndNormalizesAsLuaNumbers()
    local m = library()
    testAssert.eq(m.i32.mul(2147483647, 2), -2)
    testAssert.eq(m.u32.mul(4294967295, 2), 4294967294)
    testAssert.eq(m.i32.wrap(4294967295), -1)
    testAssert.eq(m.u32.wrap(-1), 4294967295)
    testAssert.eq(type(m.i32.mul(3, 7)), "number", "i32 runtime representation")
    testAssert.eq(type(m.u32.mul(3, 7)), "number", "u32 runtime representation")
end

function M.unsignedDivisionAndRemainderDefineZeroDivisors()
    local m = library()
    testAssert.eq(m.u32.div(4294967295, 65536), 65535)
    testAssert.eq(m.u32.mod(4294967295, 65536), 65535)
    testAssert.eq(m.u32.div(17, 0), 0)
    testAssert.eq(m.u32.mod(17, 0), 0)
end

function M.binary16StorageConversionsAreBitDefined()
    local f32 = library().f32
    local decode = {
        [0x0000] = 0x00000000,
        [0x8000] = 0x80000000,
        [0x0001] = 0x33800000,
        [0x03ff] = 0x387fc000,
        [0x0400] = 0x38800000,
        [0x3c00] = 0x3f800000,
        [0xc000] = 0xc0000000,
        [0x7c00] = 0x7f800000,
        [0xfc00] = 0xff800000,
        [0x7e01] = 0x7fc00000,
    }
    for half, single in pairs(decode) do
        testAssert.eq(f32.tobits(f32.fromf16bits(half)), single, ("decode 0x%04x"):format(half))
    end

    local encode = {
        [0x00000000] = 0x0000,
        [0x80000000] = 0x8000,
        [0x33000000] = 0x0000,
        [0x33000001] = 0x0001,
        [0x33800000] = 0x0001,
        [0x38800000] = 0x0400,
        [0x3f800000] = 0x3c00,
        [0x477fe000] = 0x7bff,
        [0x477ff000] = 0x7c00,
        [0x7f800000] = 0x7c00,
        [0xff800000] = 0xfc00,
        [0x7fc12345] = 0x7e00,
        [0xffc12345] = 0x7e00,
    }
    for single, half in pairs(encode) do
        testAssert.eq(f32.tof16bits(f32.frombits(single)), half, ("encode 0x%08x"):format(single))
    end
end

function M.bfloat16StorageConversionsAreBitDefined()
    local f32 = library().f32
    local decode = {
        [0x0000] = 0x00000000,
        [0x8000] = 0x80000000,
        [0x3f80] = 0x3f800000,
        [0xbf80] = 0xbf800000,
        [0x7f80] = 0x7f800000,
        [0xff80] = 0xff800000,
        [0x7fc1] = 0x7fc00000,
    }
    for short, single in pairs(decode) do
        testAssert.eq(f32.tobits(f32.frombf16bits(short)), single, ("decode 0x%04x"):format(short))
    end

    local encode = {
        [0x00000000] = 0x0000,
        [0x80000000] = 0x8000,
        [0x3f800000] = 0x3f80,
        [0x3f808000] = 0x3f80,
        [0x3f818000] = 0x3f82,
        [0x7f800000] = 0x7f80,
        [0xff800000] = 0xff80,
        [0x7fc12345] = 0x7fc0,
        [0xffc12345] = 0x7fc0,
    }
    for single, short in pairs(encode) do
        testAssert.eq(f32.tobf16bits(f32.frombits(single)), short, ("encode 0x%08x"):format(single))
    end
end

function M.binary32ExponentialIsPolynomialAndBounded()
    local f32 = library().f32
    testAssert.eq(f32.tobits(f32.exp(0.0)), 0x3f800000, "exp zero")
    testAssert.eq(f32.tobits(f32.exp(f32.frombits(0x7fc12345))), 0x7fc00000, "exp NaN")
    testAssert.eq(f32.tobits(f32.exp(-math.huge)), 0x00000000, "negative saturation")
    local samples = {-20.0, -10.0, -1.0, 1.0, 10.0, 80.0, 88.0}
    for _, value in ipairs(samples) do
        local got = f32.exp(value)
        local relative = math.abs(got - math.exp(value)) / math.exp(value)
        assert(relative < 0.00001, ("exp approximation at %g: %.9g"):format(value, relative))
    end
end

function M.multiplicationKeepsEveryLowProductBit()
    local m = library()
    local values = {0, 1, 65535, 65536, 2147483647, 2147483648, 4294967295, 0x12345678, 0xdeadbeef,}
    for _, left in ipairs(values) do
        for _, right in ipairs(values) do
            -- The low 32 bits of the product, from 16-bit halves a double holds
            -- exactly.
            local leftHigh, leftLow = math.floor(left / 65536), left % 65536
            local rightHigh, rightLow = math.floor(right / 65536), right % 65536
            local middle = (leftHigh * rightLow + leftLow * rightHigh) % 65536
            local expected = (leftLow * rightLow + middle * 65536) % 4294967296
            testAssert.eq(m.u32.mul(left, right), expected, ("0x%08x * 0x%08x"):format(left, right))
        end
    end
end

function M.rotationCountsAreMaskedAndSignednessIsExplicit()
    local m = library()
    testAssert.eq(m.u32.rotateleft(0x80000001, 33), 3)
    testAssert.eq(m.u32.rotateleft(0x80000001, 1), 3)
    testAssert.eq(m.i32.rotateright(1, 1), -2147483648)
end

function M.conversionsUseTheNamedWidth()
    local m = library()
    testAssert.eq(m.i32.fromu32(4294967295), -1)
    testAssert.eq(m.i32.tou32(-1), 4294967295)
    testAssert.eq(m.u32.fromi32(-2147483648), 2147483648)
    testAssert.eq(m.u32.toi32(2147483648), -2147483648)
end

function M.unsignedBitCountsDefineZeroAndLaneOrderCases()
    local m = library()
    testAssert.eq(m.u32.popcount(0), 0)
    testAssert.eq(m.u32.popcount(0xffffffff), 32)
    testAssert.eq(m.u32.popcount(0x80000005), 3)
    testAssert.eq(m.u32.trailingzeros(0), 32)
    testAssert.eq(m.u32.trailingzeros(0x80000000), 31)
    testAssert.eq(m.u32.trailingzeros(0x28), 3)
    testAssert.eq(m.u32.leadingzeros(0), 32)
    testAssert.eq(m.u32.leadingzeros(1), 31)
    testAssert.eq(m.u32.leadingzeros(0x40000000), 1)
end

function M.unsignedWideBitCountsAndPrefixParityCoverEveryBit()
    local u64 = library().u64
    local zero = 0ULL
    local wide = 0x8000000000000005ULL
    testAssert.eq(u64.popcount(zero), 0)
    testAssert.eq(u64.popcount(wide), 3)
    testAssert.eq(u64.trailingzeros(zero), 64)
    testAssert.eq(u64.trailingzeros(0x100000000ULL), 32)
    testAssert.eq(u64.leadingzeros(zero), 64)
    testAssert.eq(u64.leadingzeros(wide), 0)
    assert(u64.prefixxor(5ULL) == 3ULL, "prefix parity of 5")
    assert(u64.prefixxor(1ULL) == 18446744073709551615ULL, "prefix parity of 1")
end

function M.canonicalSignedIntegersWidenWithoutLosingUnsignedContracts()
    -- Signed integers are the canonical integer subtype of number. Unsigned
    -- annotations retain their separate static arithmetic and range contract.
    testAssert.eq(errorCodes("local n: number = 1LL"), "")
    testAssert.eq(errorCodes("local i: integer = 1LL"), "")
    testAssert.eq(errorCodes("local x: int64 = 1.5"), "NUPP2001")
    -- Integer tokens retain all signed64 bits. Floats and negative unsigned
    -- initializers still require an explicit conversion.
    testAssert.eq(errorCodes("local x: int64 = 1"), "")
    testAssert.eq(errorCodes("local x: int64 = 4294967296"), "")
    testAssert.eq(errorCodes("local x: uint64 = 1"), "")
    testAssert.eq(errorCodes("local x: uint64 = -1"), "NUPP2001")
    testAssert.eq(errorCodes("local x: int64 = 9007199254740994"), "")
    testAssert.eq(errorCodes("local x: uint64 = -1LL"), "NUPP2001")
    testAssert.eq(errorCodes("local x: int64 = 1ULL"), "NUPP2001")
    testAssert.eq(errorCodes("local w: int32 = 1\nlocal x: int64 = w"), "")
    testAssert.eq(errorCodes("local n: number = 1\nlocal x: int64 = n"), "NUPP2001")
    testAssert.eq(
        errorCodes(
            table.concat(
                {
                    "local big: int64 = 1LL",
                    "local ubig: uint64 = 1ULL",
                    "local same: int64 = big",
                    "local usame: uint64 = ubig",
                    "return same, usame",
                },
                "\n"
            )
        ),
        ""
    )
    -- Signed arithmetic retains integer results; mixed unsigned operands select
    -- the explicit unsigned family.
    testAssert.eq(
        errorCodes(
            table.concat(
                {
                    "local a: int64 = 1LL + 1",
                    "local b: uint64 = 1LL + 1ULL",
                    "local c: int64 = -1LL",
                    "local d: boolean = 1ULL < -1LL",
                    "local e: boolean = 1LL == 1",
                    "local f: int64 = 7LL // 2",
                    "return a, b, c, d, e, f",
                },
                "\n"
            )
        ),
        ""
    )
    testAssert.eq(errorCodes("local a: int64 = 1LL + 1ULL"), "NUPP2001")
    -- A numeric loop with integer initial value and step keeps an integer counter.
    testAssert.eq(errorCodes("for i = 1LL, 3LL do end"), "")
    -- A physical slot converts on the store and loads the declared width back.
    testAssert.eq(
        errorCodes(
            table.concat(
                {
                    "local struct S",
                    "   big: int64",
                    "end",
                    "local s = S(1)",
                    "s.big = 2",
                    "local back: int64 = s.big",
                    "return back",
                },
                "\n"
            )
        ),
        ""
    )
end

function M.physicalStoresRefuseLiteralsTheSlotCannotHold()
    -- a real C store converts to the slot's width, so a literal outside it lands
    -- as a different value: 300 in a byte is 44, 1.9 in an int32 is 1
    local S = table.concat(
        {
            "local struct S",
            "   a: int32",
            "   b: uint8",
            "   f: float32",
            "   big: int64",
            "   ubig: uint64",
            "end",
            "local s = S(1, 2, 3.0, 4, 5)",
        },
        "\n"
    ) .. "\n"
    testAssert.eq(errorCodes(S .. "s.a = 2147483648"), "NUPP2001")
    testAssert.eq(errorCodes(S .. "s.a = 1.9"), "NUPP2001")
    testAssert.eq(errorCodes(S .. "s.b = 300"), "NUPP2001")
    testAssert.eq(errorCodes(S .. "s.b = -1"), "NUPP2001")
    testAssert.eq(errorCodes(S .. "s.f = 1e40"), "NUPP2001")
    testAssert.eq(errorCodes(S .. "s.ubig = -1"), "NUPP2001")
    testAssert.eq(errorCodes(S .. "s.big = 9223372036854775808"), "NUPP2001")
    testAssert.eq(errorCodes(S .. "s.ubig = 18446744073709551616"), "NUPP2001")
    testAssert.eq(
        errorCodes(
            table.concat(
                {
                    "local struct S",
                    "   a: int32",
                    "   b: uint8",
                    "   f: float32",
                    "end",
                    "local s = S(1.9, 300, 1e40)",
                    "return s",
                },
                "\n"
            )
        ),
        "NUPP2202,NUPP2202,NUPP2202"
    )
    -- in range, the store's own conversion is the point: an inexact float narrows
    testAssert.eq(
        errorCodes(
            S .. table.concat(
                {"s.a = -2147483648", "s.b = 255", "s.f = 0.1", "s.big = 9007199254740993", "s.ubig = 0", "return s",},
                "\n"
            )
        ),
        ""
    )
end

-- `+`, `-` and `*` between established values of one 32-bit width are that
-- width's wrapping operation and establish their result; a literal in range
-- joins in. Mixed widths, a `number` operand, an erased claim, and every
-- other operator keep LuaJIT's meaning and produce `number`.
function M.arithmeticBetweenOneFixedWidthWrapsAndEstablishes()
    testAssert.eq(
        errorCodes(
            table.concat(
                {
                    "local function wrapAdd(a: uint32, b: uint32): uint32",
                    "   return a + b",
                    "end",
                    "local function step(cursor: uint32, first: uint32): uint32",
                    "   return cursor + first - 1",
                    "end",
                    "local function signedMul(a: int32, b: int32): int32",
                    "   return a * b",
                    "end",
                    "local function stays(a: uint32): uint32",
                    "   local next: uint32 = a * 2",
                    "   return next + a",
                    "end",
                    "local function widened(a: uint32): number",
                    "   local asNumber: number = a * 1.0",
                    "   return asNumber + a * 0.5",
                    "end",
                    "return wrapAdd, step, signedMul, stays, widened",
                },
                "\n"
            )
        ),
        ""
    )
    for _, case in ipairs({
        {"local function f(a: uint32, b: int32): uint32 return a + b end", "NUPP2011"},
        {"local function f(a: uint32, b: integer): uint32 return a + b end", "NUPP2011"},
        {"local function f(a: uint32, b: number): uint32 return a + (b as uint32) end", "NUPP2011"},
        {"local function f(a: uint32, b: uint32): uint32 return a / b end", "NUPP2011"},
        {"local function f(a: uint32): uint32 return a + 4294967296 end", "NUPP2011"},
    }) do
        testAssert.eq(errorCodes(case[1] .. "\nreturn f"), case[2], case[1])
    end

    local source = table.concat(
        {
            "local function wrapAdd(a: uint32, b: uint32): uint32",
            "   return a + b",
            "end",
            "local function wrapSub(a: uint32): uint32",
            "   return a - 1",
            "end",
            "local function signedMul(a: int32, b: int32): int32",
            "   return a * b",
            "end",
            "local function plain(a: integer, b: integer): integer",
            "   return a + b",
            "end",
            "return wrapAdd, wrapSub, signedMul, plain",
        },
        "\n"
    )
    local wrapAdd, wrapSub, signedMul, plain = run(source, "fixed-arithmetic.nupp")
    testAssert.eq(wrapAdd(4294967295, 1), 0, "uint32 addition wraps")
    testAssert.eq(wrapSub(0), 4294967295, "uint32 subtraction wraps")
    testAssert.eq(signedMul(65536, 65536), 0, "int32 multiplication wraps")
    testAssert.eq(signedMul(-2147483648, -1), -2147483648, "and keeps the sign convention")
    testAssert.eq(plain(4294967295, 1), 4294967296, "integer arithmetic does not")
end

function M.unsignedBitOperatorsKeepTheirCanonicalRange()
    local source = [[
local function bits(a: uint32, b: uint32): (uint32, uint32, uint32, uint32, uint32, uint32)
    return a & b, a | b, a ~ b, a << 1, a >> 1, ~a
end
return bits
]]
    local bits = run(source, "unsigned-bits.nupp")
    local a, b, c, d, e, f = bits(0x80000001, 0xffffffff)
    testAssert.eq(a, 0x80000001)
    testAssert.eq(b, 0xffffffff)
    testAssert.eq(c, 0x7ffffffe)
    testAssert.eq(d, 2)
    testAssert.eq(e, 0x40000000)
    testAssert.eq(f, 0x7ffffffe)
end

function M.constantShiftsMustFitAnExplicitWidth()
    for _, kind in ipairs({"int32", "uint32", "uint64"}) do
        local width = (kind == "int32" or kind == "uint32") and 32 or 64
        for _, operator in ipairs({"<<", ">>"}) do
            for _, count in ipairs({
                tostring(width),
                tostring(-width),
                "(" .. width .. " + 1)",
                tostring(width) .. "ULL",
                "(1 << " .. (width == 32 and 5 or 6) .. ")",
                "(31.5 + " .. (width - 31.5) .. ")"
            }) do
                testAssert.eq(
                    errorCodes("local x: " .. kind .. " = 1\nlocal y = x " .. operator .. " " .. count),
                    "NUPP2003",
                    kind .. operator .. count
                )
            end
            testAssert.eq(
                errorCodes("local x: " .. kind .. " = 1\nlocal y = x " .. operator .. " " .. (width - 1)),
                "",
                "the final bit is in range"
            )
        end
    end
    testAssert.eq(errorCodes("const count = 32\nlocal x: uint32 = 1\nlocal y = x << count"), "NUPP2003")
    testAssert.eq(errorCodes("local x: uint64 = 1\nlocal y = x << 0xffffffffffffffffULL"), "NUPP2003")
    testAssert.eq(errorCodes("local x: uint32 = 1\nlocal y = x << (8 >> -2)"), "NUPP2003")
    testAssert.eq(errorCodes("local x: uint32 = 1\nlocal y = x << (1 << 64)"), "")
    for _, count in ipairs({
        "(18446744073709551615ULL + 1ULL)",
        "(100ULL // 0xffffffffffffffffULL)",
        "(0xffffffffffffffffULL // 0xffffffffffffffffULL)",
        "(0xffffffffffffffffULL % 0xffffffffffffffffULL)"
    }) do
        testAssert.eq(errorCodes("local x: uint32 = 1\nlocal y = x << " .. count), "", count)
    end
    testAssert.eq(errorCodes("local x: integer = 1\nlocal y = x << 64"), "")
    testAssert.eq(errorCodes("local x: int64 = 1\nlocal y = x << 64"), "", "int64 is an alias of integer")
    testAssert.eq(errorCodes("local x = 1 << 64\nlocal y = ~1"), "")
end

-- A byte read is typed `uint32` but holds an `int32` as surely, so inside an
-- `@aot` body an `int32` accumulator takes it as the wrapping signed add of
-- two `int32` values. Outside one the mixed widths still
-- answer `integer`, which the accumulator then refuses.
function M.aNarrowUnsignedLoadAccumulatesIntoASignedWidthInsideAot()
    local body = table.concat(
        {
            'local span = require("bytes.span")',
            "@aot",
            "local function sum(borrows input: span.Span<uint8>, factor: int32): int32",
            "   local carry: int32 = 0",
            "   for i = 1, #input do",
            "      carry = carry + input[i] * factor",
            "      carry = carry - input[i]",
            "   end",
            "   return carry",
            "end",
            "return sum",
        },
        "\n"
    )
    testAssert.eq(errorCodes(body), "", "an int32 accumulator takes a byte read inside an @aot body")
    local plain = body:gsub("@aot\n", "")
    assert(errorCodes(plain):find("NUPP2011", 1, true), "outside an @aot body the mixed widths stay an integer")
    local result = parser.parse(body, "byte-carry.nupp")
    testAssert.eq(#result.errors, 0, "the body parses")
    testAssert.eq(#check.check(result, "byte-carry.nupp", sharedEnv), 0, "and checks")
    local adds = 0

    local function walk(node, seen)
        if type(node) ~= "table" or seen[node] then
            return
        end
        seen[node] = true
        if node.kind == "binop" and node.fixedArithmetic == "i32.add" then
            adds = adds + 1
        end
        for _, child in pairs(node) do
            walk(child, seen)
        end
    end

    walk(result, {})
    testAssert.eq(adds, 1, "the operator is annotated as the signed wrapping add")
end

function M.compoundAssignmentsStoreTheOrdinaryOperatorResult()
    for _, row in ipairs({
        {"int64", "integer", "+=", ""},
        {"int64", "number", "+=", "NUPP2001"},
        {"int64", "float64", "+=", "NUPP2001"},
        {"int64", "integer", "/=", "NUPP2001"},
        {"uint64", "float64", "+=", "NUPP2001"},
        {"number", "float64", "+=", ""},
        {"float64", "integer", "+=", ""},
    }) do
        local source = "local function update(value: " .. row[
            1
        ] .. ", operand: " .. row[
            2
        ] .. "): " .. row[1] .. "\nvalue " .. row[3] .. " operand\nreturn value\nend\nreturn update"
        testAssert.eq(errorCodes(source), row[4], source)
    end
    testAssert.eq(
        errorCodes(
            "local function update(value: int64, operand: integer): nil\nvalue = value ^ operand\nend\nreturn update"
        ),
        "NUPP2001"
    )
    testAssert.eq(
        run([[
local value: uint32 = math.u32.wrap(4294967295)
value += 1
return value
]], "compound-uint32.nupp"),
        0
    )
end

function M.sixtyFourBitIntegersCountLoopsAssignCompoundlyAndRecurse()
    -- Signed counters accept numeric bounds; unsigned counters stay explicit.
    testAssert.eq(errorCodes("local n: int64 = 3\nfor i = 1, n do end"), "")
    testAssert.eq(errorCodes("local n: uint64 = 3\nfor i = 1ULL, n, 1 do end"), "")
    testAssert.eq(errorCodes("local n: int64 = 3\nlocal m: number = 2\nfor i = m, n do end"), "")
    testAssert.eq(errorCodes("local n: int64 = 3\nlocal u: uint64 = 1\nfor i = u, n do end"), "NUPP2001")
    testAssert.eq(errorCodes("local n: int64 = 3\nfor i = 1, n do local j: int64 = i end"), "")
    testAssert.eq(errorCodes("local n: int64 = 3\nfor i = 1, n do local j: number = i end"), "")
    -- A compound assignment uses its declared arithmetic family and stores the result.
    testAssert.eq(errorCodes("local x: int64 = 1\nx += 10\nx *= 2"), "")
    testAssert.eq(errorCodes("local x: uint64 = 1\nx <<= 3\nx += 1ULL"), "")
    -- A generic numeric operand remains generic; it cannot narrow into integer.
    testAssert.eq(errorCodes("local x: int64 = 1\nlocal n: number = 2\nx += n"), "NUPP2001")
    -- A recursive local function's result is its declared result.
    testAssert.eq(
        errorCodes(
            table.concat(
                {
                    "local function fib(n: int64): int64",
                    "    if n < 2 then return n end",
                    "    return fib(n - 1) + fib(n - 2)",
                    "end",
                    "return fib(10)",
                },
                "\n"
            )
        ),
        ""
    )
    -- The VM counts, stores, and recurses without losing integer bits.
    local total, fib, descending, product = run(
        table.concat(
            {
                "local n: int64 = 5",
                "local total: int64 = 0",
                "for i = 1, n do",
                "    total += i",
                "end",
                "local function fib(k: int64): int64",
                "    if k < 2 then return k end",
                "    return fib(k - 1) + fib(k - 2)",
                "end",
                "local steps: int64 = 0",
                "for i = n, 1, -1 do",
                "    steps = steps + 1",
                "end",
                "local product: uint64 = 1",
                "for i = 1ULL, 20ULL do",
                "    product *= i",
                "end",
                "return total == 15LL, fib(20) == 6765LL, steps == 5LL, product == 2432902008176640000ULL",
            },
            "\n"
        ),
        "fixed-width-boxed-loops.nupp"
    )
    testAssert.eq(total, true)
    testAssert.eq(fib, true)
    testAssert.eq(descending, true)
    testAssert.eq(product, true)
end

function M.signedLoopsAllowOrdinaryNumericBoundsAndSteps()
    testAssert.eq(
        errorCodes(
            [[
local stop: number = 3
local step: number = -1
for i = 1LL, stop do end
for i = 3LL, 1LL, step do end
for i = 1LL, 3LL, 1LL do end
]]
        ),
        ""
    )
    testAssert.eq(errorCodes("local stop: number = 3\nfor i = 1ULL, stop do end"), "NUPP2001")
    -- Numeric mode does not change the existing loop-binding policy.
    testAssert.eq(errorCodes("for i = 1LL, 3LL do i = 2LL end"), "")
    testAssert.eq(errorCodes("for _ = 1LL, 3LL do for _, value in ipairs({1}) do end end"), "")
    testAssert.eq(errorCodes("for i = 1LL, 3LL do local i = 2LL end"), "")
end

function M.unsignedFormattingKeepsStaticMagnitudeAndRespectsCalleeBindings()
    local direct, alias, parens, interpolation, concat, erased, shadowed, reassigned = run(
        [[
local value: uint64 = 18446744073709551615ULL
local convert = tostring
local alias = convert
local function erased(value: any): string return tostring(value) end
local direct = tostring(value)
local aliased = alias(value)
local parens = (tostring)(value)
local interpolated = `value=${value}`
local concatenated = "[" .. value .. "]"
local function custom(value: uint64): string return "custom" end
local changed: any = tostring
changed = custom
local changedResult = changed(value)
local function apply(tostring: any): string return (tostring)(value) end
assert(apply(custom) == "custom")
local function captured(): string return alias(value) end
assert(captured() == "18446744073709551615")
do
    local tostring = custom
    return direct, aliased, parens, interpolated, concatenated, erased(value), tostring(value), changedResult
end
]],
        "unsigned-formatting.nupp"
    )
    testAssert.eq(direct, "18446744073709551615")
    testAssert.eq(alias, direct)
    testAssert.eq(parens, direct)
    testAssert.eq(interpolation, "value=" .. direct)
    testAssert.eq(concat, "[" .. direct .. "]")
    testAssert.eq(erased, "-1")
    testAssert.eq(shadowed, "custom")
    testAssert.eq(reassigned, "custom")
    testAssert.eq(
        run(
            [[
local function erased(value: any): string return `${value}` .. "|" .. value end
return erased(18446744073709551615ULL)
]],
            "unsigned-erased-formatting.nupp"
        ),
        "-1|-1"
    )
    testAssert.eq(
        run(
            [[
local value: uint64 = 9223372036854775808ULL
local tostring = tostring
return tostring(value)
]],
            "unsigned-shadow-initializer.nupp"
        ),
        "9223372036854775808"
    )
end

function M.unsignedFloatArithmeticUsesMagnitudeInBothOperandPositions()
    testAssert.eq(
        run(
            [[
local value: uint64 = 18446744073709551615ULL
local magnitude: float64 = 18446744073709551616.0
assert(value + 0.0 == magnitude)
assert(0.0 + value == magnitude)
assert(value - 0.0 == magnitude)
assert(0.0 - value == -magnitude)
assert(value * 0.5 == 9223372036854775808.0)
assert(0.5 * value == 9223372036854775808.0)
assert(value / 1ULL == magnitude)
assert(1.0 / value > 0.0)
assert(value // 2.0 == 9223372036854775808.0)
assert(1.0 // value == 0.0)
assert(value % 2.0 == 0.0)
assert(1.0 % value == 1.0)
assert(value ^ 1ULL == magnitude)
assert(1.0 ^ value == 1.0)
local function erased(value: any): number return value + 0.0 end
assert(erased(value) == -1.0)
return true
]],
            "unsigned-float-arithmetic.nupp"
        ),
        true
    )
end

function M.unsignedFloatComparisonsKeepExactIntegersAndNanRules()
    testAssert.eq(
        run(
            [[
local wide: uint64 = 9007199254740993ULL
local rounded: float64 = 9007199254740992.0
assert(wide > rounded and wide >= rounded and wide ~= rounded, "unsigned comparison 1")
assert(not (wide < rounded) and not (wide <= rounded) and not (wide == rounded), "unsigned comparison 2")
assert(rounded < wide and rounded <= wide and rounded ~= wide, "unsigned comparison 3")
assert(not (rounded > wide) and not (rounded >= wide) and not (rounded == wide), "unsigned comparison 4")
local max: uint64 = 18446744073709551615ULL
assert(max < 18446744073709551616.0 and max ~= 18446744073709551616.0, "unsigned comparison 5")
local high: uint64 = 9223372036854775808ULL
assert(high == 9223372036854775808.0, "unsigned high equality")
local retained: uint64 = high
local copy = high
assert(copy == 9223372036854775808.0)
local copied: uint64 = copy
assert(tostring(retained) == "9223372036854775808" and tostring(copied) == "9223372036854775808")
assert(high >= 9223372036854775808.0, "unsigned high ordering high=" .. high)
assert(max > -0.5 and -0.5 < max, "unsigned comparison 7")
local small: uint64 = 1ULL
assert(small < 1.5 and 1.5 > small and small > -0.5, "unsigned comparison 8")
local nan: float64 = 0.0 / 0.0
assert(not (max < nan) and not (max <= nan) and not (max > nan) and not (max >= nan), "unsigned comparison 9")
assert(not (nan < max) and not (nan <= max) and not (nan > max) and not (nan >= max), "unsigned comparison 10")
assert(max ~= nan and nan ~= max and not (max == nan) and not (nan == max), "unsigned comparison 11")
local function erased(value: any): boolean return value < 0.0 and value == -1.0 end
assert(erased(max), "unsigned comparison 12")
local function mixed(value: number): boolean return max < value end
assert(mixed(0.0), "unsigned comparison 13")
local function erasedEquality(value: any): boolean
    assert(value == 18446744073709551615ULL)
    return value < 0.0 and tostring(value) == "-1"
end
local function numberEquality(value: number): boolean
    assert(value == 18446744073709551615ULL)
    return value < 0.0 and tostring(value) == "-1"
end
assert(erasedEquality(max) and numberEquality(max as any))
local signed: integer = 1
assert(signed == 1.0)
local stillSigned: integer = signed
local floating: float64 = 1.0
assert(floating == 1)
local stillFloating: float64 = floating
local function optional(value: integer?): integer
    assert(value == 1.0)
    local retained: integer = value
    return retained
end
assert(optional(stillSigned) == 1 and tostring(stillFloating) == "1.0")
local function pick(value: 1 | 2): 1 | 2
    if value == 1.0 then
        local one: 1 = value
        return one
    else
        return value
    end
end
assert(pick(1) == 1 and pick(2) == 2)
return true
]],
            "unsigned-float-comparisons.nupp"
        ),
        true
    )
end

function M.unsignedIntegerDivisionAndOrderingReadTheValue()
    testAssert.eq(
        run(
            [[
local max: uint64 = 18446744073709551615ULL
local high: uint64 = 9223372036854775808ULL
local one: uint64 = 1ULL
assert(not (max < one) and one < max and max > one and not (max <= one), "unsigned ordering")
assert(high > one and not (high <= one) and high >= high and one <= high, "unsigned ordering past 2^63")
assert(max // 2ULL == 9223372036854775807ULL, "max // 2")
assert(max % 10ULL == 5ULL, "max % 10")
assert(max // high == 1ULL and max % high == 9223372036854775807ULL, "a divisor past 2^63")
assert(high // max == 0ULL and high % max == high, "a dividend below a wide divisor")
assert(max // max == 1ULL and max % max == 0ULL, "a value by itself")
assert(max // 3ULL == 6148914691236517205ULL and max % 3ULL == 0ULL, "an odd divisor")
assert(high // 10ULL == 922337203685477580ULL and high % 10ULL == 8ULL, "past 2^63 by ten")
assert(tostring(max // 2) == "9223372036854775807", "an integer divisor")
assert(not pcall(function(): uint64 return max // (one - one) end), "division by zero raises")
assert(not pcall(function(): uint64 return max % (one - one) end), "modulo by zero raises")
return true
]],
            "unsigned-integer-division.nupp"
        ),
        true
    )
end

function M.wideOrderingKeepsOriginalEvaluationOrder()
    local answer, order = run(
        [[
local order = ""
local function left(): int64 order ..= "L"; return 3 end
local function right(): int64 order ..= "R"; return 2 end
local answer = left() > right()
return answer, order
]],
        "wide-ordering.nupp"
    )
    testAssert.eq(answer, true)
    testAssert.eq(order, "LR")
end

function M.unsignedConversionsReadOperandsOnceInSourceOrder()
    local order, comparison, arithmetic, formatted = run(
        [[
local order = ""
local value: uint64 = 18446744073709551615ULL
local function left(): uint64 order ..= "L"; return value end
local function right(): float64 order ..= "R"; value = 1ULL; return 2.0 end
local comparison = left() > right()
value = 18446744073709551615ULL
local arithmetic = left() + right()
value = 18446744073709551615ULL
local direct = value + right()
assert(direct == 18446744073709551616.0)
value = 18446744073709551615ULL
local directComparison = value > right()
assert(directComparison)
value = 18446744073709551615ULL
local convert: any = tostring
local formatted = convert(value, right())
return order, comparison, arithmetic, formatted
]],
        "unsigned-evaluation-order.nupp"
    )
    testAssert.eq(order, "LRLRRRR")
    testAssert.eq(comparison, true)
    testAssert.eq(arithmetic, 18446744073709551616.0)
    testAssert.eq(formatted, "18446744073709551615")
end

return M
