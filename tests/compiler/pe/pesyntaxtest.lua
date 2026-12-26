-- The statements and expressions the partial evaluator compiles last: every function of
-- the core guest fixture holds one of them (a required module read as a value, a
-- pragma, a local type alias, a short function, an unsigned 64-bit literal, `~>>`, an
-- optional read or call, an interpolated or dedented string, a comptime block, plucked
-- arguments, a switch, do or or-exit expression among other operands), and the
-- evaluator builds each into the tagged guest graph. The core runs the fixture
-- (tests/core/guests/run.lua, case peSyntax).
local places = require("tests.helpers.places")
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local recordfactory = require("tests.helpers.recordfactory")
local paths = require("tests.helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local contracts = require("nupp.compiler.vm.coregraphcontracts")
local semantic = require("nupp.compiler.vm.coregraphverify")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")
local numeric = require("nupp.compiler.pe.numeric")
local route = require("nupp.compiler.pe.route")
local graphops = require("tests.helpers.graphops")
local M = {}

local NAME = "nupp.core.catalogpesyntax"
local PATH = paths.tests .. "/core/catalog-pe-syntax.nupp"
local CHECKS = {name = "nupp.core.catalogpesyntaxchecks", path = paths.tests .. "/core/catalog-pe-syntax-checks.nupp"}

-- The fixture's two modules, checked in order, the required one first.
local function checked()
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local declared = env.ensureProjectIndex(env).declaredModules
    local out = {}
    for index, source in ipairs({CHECKS, {name = NAME, path = PATH}}) do
        local file = assert(io.open(source.path, "rb"))
        local text = file:read("a")
        file:close()
        local parsed = parser.parse(text, source.path)
        test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
        local diagnostics, moduleType = checker.check(parsed, source.path, env, {
            moduleName = source.name,
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", places.line(diagnostic, parsed.source) .. ": " .. diagnostic.message)
        end
        declared[source.name] = true
        env.loaded[source.name] = {type = moduleType, exports = parsed.moduleExports}
        out[index] = {name = source.name, path = source.path, parsed = parsed, diagnostics = diagnostics}
    end

    return out
end

-- The modules `sources` name, each `{name, path, text}`, checked in order.
local function checkedSources(sources)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local declared = env.ensureProjectIndex(env).declaredModules
    local out = {}
    for index, source in ipairs(sources) do
        local parsed = parser.parse(source.text, source.path)
        test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
        local diagnostics, moduleType = checker.check(parsed, source.path, env, {
            moduleName = source.name,
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", places.line(diagnostic, parsed.source) .. ": " .. diagnostic.message)
        end
        declared[source.name] = true
        env.loaded[source.name] = {type = moduleType, exports = parsed.moduleExports}
        out[index] = {name = source.name, path = source.path, parsed = parsed, diagnostics = diagnostics}
    end

    return out
end

local inputs = checked()
function M.inheritedDefaultsUseTheCatalogsCheckedInterface()
    local name = "pecatalogdefaults"
    local fixture = {
        name = name,
        path = "=pecatalogdefaults.nupp",
        text = [[
module pecatalogdefaults

local interface Base
    function value(self): integer
        return 42
    end
end

local interface Derived is Base
end
]]
    }

    local function interfaces(input)
        local declarations = {}
        for _, statement in ipairs(input.parsed.root.blocks[1].stats) do
            if statement.kind == "recordDecl" then
                declarations[statement.name.text] = statement
            end
        end

        return declarations
    end

    local previous = checkedSources({fixture})[1]
    local current = checkedSources({fixture})[1]
    local priorBase = assert(interfaces(previous).Base)
    local active = interfaces(current)
    local base, derived = active.Base, active.Derived
    assert(priorBase.name.definition ~= base.name.definition)
    assert(#derived.inheritedDefaultNames == 1)

    -- A checked dependency can retain the nominal from an earlier check.
    derived.supertypes[1].resolvedSupertype = priorBase.resolvedType
    local catalog = program.describe({current}, name)
    local inherited = assert(catalog.inheritTokens[derived][derived.inheritedDefaultNames[1].from])
    test.eq(inherited.definition == base.name.definition, true)
end

function M.recordTestsUseTheCatalogsCheckedRecord()
    local name = "pecatalogrecordtest"
    local fixture = {
        name = name,
        path = "=pecatalogrecordtest.nupp",
        text = [[
module pecatalogrecordtest

local record Token
    value: integer
end

export function accepts(value: any): boolean
    return value is Token
end
]]
    }

    local function find(root, kind)
        if root.kind == kind then
            return root
        end
        for _, node in ipairs(root) do
            local found = find(node, kind)
            if found then
                return found
            end
        end
    end

    local previous = checkedSources({fixture})[1]
    local current = checkedSources({fixture})[1]
    local priorRecord = assert(find(previous.parsed.root, "recordDecl"))
    local record = assert(find(current.parsed.root, "recordDecl"))
    local checkedTest = assert(find(current.parsed.root, "isExpr"))
    assert(priorRecord ~= record)

    checkedTest.typeTestTarget = priorRecord.resolvedType
    local catalog = recordfactory.describe({current}, name)
    local resolved = assert(catalog.recordTests[checkedTest], "record test has no catalog declaration")
    test.eq(resolved.declaration == record, true)
end

-- The catalog makes a switch's type tests, which the core form reads, so
-- the program is described first.
local described = recordfactory.describe(inputs, NAME)
local refused = {}
local core = coreform.desugar(inputs[2].parsed.root, PATH, refused)
local built = program.compile(described, route.profile())

function M.theCoreFormRefusesNothing()
    for _, reasons in pairs(refused) do
        error(reasons[1])
    end
end

function M.everyFunctionOwnerIsBuilt()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
        end
    end
    assert(functions >= 50, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- Arguments plucked from a dotted path read the path once, before its
-- fields.
function M.pluckedPathsAreReadOnce()
    test.eq(graphops.count(graphops.named(built, NAME).pluckedPath, "GetIdx"), 3)
end

-- What each named function requires, calls, reads and writes, including its
-- error paths. A function with no counts here fails.
function M.functionsCallAsRecorded()
    local expected = {
        add = "0 0 0 0 0",
        aliased = "0 0 0 0 0",
        area = "0 0 0 0 0",
        boxed = "0 1 1 2 0",
        checked = "0 0 1 1 0",
        close = "0 0 0 1 0",
        counted = "0 1 1 3 0",
        crcStep = "0 5 0 0 0",
        decoded = "0 4 0 0 0",
        dedented = "0 0 0 0 0",
        described = "0 5 0 0 0",
        discard = "0 0 2 3 0",
        exits = "0 0 2 1 0",
        folded = "0 0 0 0 0",
        generated = "0 1 1 3 0",
        growing = "0 0 0 0 2",
        grown = "0 0 1 2 0",
        guarded = "0 0 0 0 0",
        halved = "0 1 0 0 0",
        -- The two reads, addition and write each have a cleanup path.
        handled = "0 19 1 8 1",
        interpolated = "0 6 0 0 0",
        knownSwitch = "0 0 0 0 0",
        labelled = "0 1 0 2 1",
        leadingZeros = "0 6 0 0 0",
        lookup = "0 0 0 2 0",
        named = "0 1 0 0 2",
        namedArea = "0 0 1 0 0",
        nestedYields = "0 0 0 0 0",
        nextKey = "0 0 0 0 0",
        noted = "0 1 0 0 0",
        odds = "0 0 0 0 0",
        operands = "0 0 5 0 0",
        placed = "0 0 0 4 2",
        plucked = "0 0 1 2 0",
        pluckedPath = "0 0 1 3 0",
        pragmas = "0 0 0 0 0",
        reassigned = "0 0 1 0 0",
        runs = "0 0 1 1 0",
        safeCalled = "0 0 1 0 0",
        safeComputed = "0 0 1 1 0",
        safeEffects = "0 0 2 1 0",
        safeField = "0 0 0 1 0",
        safeKey = "0 0 0 1 0",
        safeResults = "0 0 1 0 0",
        safeSummed = "0 0 1 1 0",
        shortened = "0 0 2 0 0",
        sign = "0 0 0 0 0",
        skipped = "0 0 1 1 0",
        squares = "0 2 0 1 1",
        step = "0 0 0 0 0",
        sum = "0 0 0 2 0",
        summed = "0 0 0 1 0",
        tally = "0 0 0 3 0",
        yielded = "0 0 0 0 0"
    }
    local graphs = graphops.named(built, NAME)
    for name in pairs(graphs) do
        assert(expected[name] or name:find("^<"), name .. " has no recorded counts")
    end
    graphops.hold(graphs, {"Require", "LibCall", "invoke", "GetIdx", "SetIdx"}, expected)
end

-- What each construct among other operands becomes.
function M.operandsAreStagedInOrder()
    local graphs = graphops.named(built, NAME)
    graphops.hold(graphs, {"blocks", "LibCall", "invoke", "GetIdx", "branch", "Eq"}, {
        safeField = "3 0 0 1 1 1",
        safeKey = "3 0 0 1 1 1",
        safeComputed = "4 0 1 1 1 1",
        safeCalled = "4 0 1 0 1 1",
        safeSummed = "4 0 1 1 1 1",
        safeEffects = "7 0 2 1 2 2",
        safeResults = "4 0 1 0 1 1",
        interpolated = "1 6 0 0 0 0",
        dedented = "1 0 0 0 0 0",
        folded = "1 0 0 0 0 0",
        namedArea = "2 0 1 0 0 0",
        plucked = "2 0 1 2 0 0",
        pluckedPath = "2 0 1 3 0 0",
        guarded = "8 0 0 0 3 1",
        exits = "5 0 2 1 1 0"
    })
    -- An optional read tests its receiver once, as the profile's `isNil`.
    graphops.hold(graphs, {"Not", "Nil"}, {safeField = "1 2", safeKey = "1 2", safeComputed = "1 2"})
end

-- A sendable literal the catalog outlined, its definition at the module's
-- level and an export handed to a call are the worker lanes' to make, as
-- the profile makes them: each owner that holds one calls the lanes.
function M.sendableClosuresAreMadeAsTheProfileMakesThem()
    local LANES = "module nupp.runtime.workerlanes\n\nlocal outlines: {[string]: any} = {}\n\n"
        .. "export function define(moduleName: string, member: string, count: integer, fn: any, source: boolean?): nil\n"
        .. "    outlines[moduleName .. member] = fn\nend\n\n"
        .. "export function outlined(moduleName: string, member: string, ...: any): any\n"
        .. "    return outlines[moduleName .. member]\nend\n\n"
        .. "export function named(fn: any, moduleName: string, member: string): any\n    return fn\nend\n"
    local JOBS = "module pesendablejobs\n\nexport function upper(value: string): string\n"
        .. "    return value:upper()\nend\n"
    local ENTRY = "module pesendable\n\nconst jobs = require(\"pesendablejobs\")\n\n"
        .. "local function run(f: @sendable function(string): string, value: string): string\n"
        .. "    return f(value)\nend\n\n"
        .. "export function prefixed(prefix: string): @sendable function(string): string\n"
        .. "    return |value: string| -> prefix .. value\nend\n\n"
        .. "local function handed(value: string): string\n    return run(jobs.upper, value)\nend\n\n"
        .. "local plain: @sendable function(string): string = |value: string| -> value .. \"!\"\n\n"
        .. "export const result = handed(\"a\") .. prefixed(\"b\")(\"c\") .. plain(\"d\")\n"

    local lanes = program.compile(
        recordfactory.describe(
            checkedSources({
                {name = "nupp.runtime.workerlanes", path = "=workerlanes.nupp", text = LANES},
                {name = "pesendablejobs", path = "=pesendablejobs.nupp", text = JOBS},
                {name = "pesendable", path = "=pesendable.nupp", text = ENTRY}
            }),
            "pesendable"
        ),
        route.profile()
    )
    local functions, calls = 0, 0
    for index, owner in ipairs(lanes.catalog.owners) do
        if owner.scope.name == "pesendable" then
            graph.verify(lanes.graphs[index])
            functions = functions + (owner.kind == "function" and 1 or 0)
            calls = calls + graphops.count(lanes.graphs[index], "invoke")
        end
    end
    test.eq(functions, 5)
    -- Two definitions, two sites and an export named, besides the calls.
    test.eq(calls, 11, "the lanes' calls")
end

-- An or-exit among other operands whose operand is known branches as it is
-- written, so the operands after it are built on a path that runs.
function M.aKnownOrExitAmongOperandsStillBranches()
    local source = "module peknownexit\n\nlocal function area(x: integer, y: integer): integer\n"
        .. "    return x * y\nend\n\nlocal function stays(): integer?\n    local some: integer? = 5\n\n"
        .. "    return area(2, some or return)\nend\n\nexport const result = stays()\n"
    local known = program.compile(
        recordfactory.describe(
            checkedSources({
                {name = "peknownexit", path = "=peknownexit.nupp", text = source}
            }),
            "peknownexit"
        ),
        route.profile()
    )
    for index, owner in ipairs(known.catalog.owners) do
        if owner.name == "stays" then
            test.eq(graphops.count(known.graphs[index], "branch"), 1)
        end
    end
    semantic.semantic(contracts.normalize(known, 8))
end

-- Named and plucked arguments are the positional list the checker bound
-- them to, with or without a catalog to have made it; a switch among
-- operands is statements and the value after them; and a construct the
-- profile owns names its hook and the operands it evaluates.
function M.operandsDesugarToTheirCoreForms()
    local source = "local record P\n    x: integer\n    y: integer\nend\n\n"
        .. "local function area(x: integer, y: integer, scale: integer?): integer\n"
        .. "    return x * y * (scale or 1)\nend\n\n"
        .. "local function named(p: P): integer\n    return area({x, y} = p, scale = 2)\nend\n\n"
        .. "local function chosen(k: integer): integer\n"
        .. "    return area(2, switch k do case 1 -> 3 else -> 4 end)\nend\n\n"
        .. "local function exits(v: integer?): integer?\n    return area(2, v or return)\nend\n\n"
        .. "local function text(n: integer): string\n    return `n ${n}`\nend\n\n"
        .. "local function called(f: (function(integer): integer)?): integer?\n    return f?.(1)\nend\n\n"
        .. "local function read(p: P?): integer?\n    return p?.x\nend\n"
    local parsed = parser.parse(source, "operands.nupp")
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    checker.check(parsed, "operands.nupp", env, {moduleName = "operands", strict = false})
    local made = coreform.desugar(parsed.root, "operands.nupp")

    local function returned(name)
        return made.byName[name].body[1].values[1]
    end

    test.eq(interpret.run(made, "named", table.pack({x = 3, y = 4}))[1], 24)
    local chosen = returned("chosen").args[2]
    test.eq(chosen.kind, "seq")
    test.eq(chosen.value.kind, "var")
    test.eq(interpret.run(made, "chosen", table.pack(1))[1], 6)
    test.eq(interpret.run(made, "chosen", table.pack(2))[1], 8)
    local exits = returned("exits").args[2]
    test.eq(exits.kind, "seq")
    test.eq(exits.stats[#exits.stats].residual, true)
    test.eq(interpret.run(made, "exits", table.pack(5))[1], 10)
    -- An exit taken inside an expression is not one interpretation follows.
    test(not pcall(interpret.run, made, "exits", table.pack(nil)), "an exit inside an expression ran")
    test.eq(returned("text").kind, "lowered")
    test.eq(returned("text").hook, "interpolation")
    test.eq(#returned("text").parts, 1)
    test.eq(returned("called").hook, "safeCall")
    test.eq(#returned("called").parts, 2)
    test.eq(returned("read").kind, "let")
    test.eq(returned("read").body.kind, "cond")
    test.eq(interpret.run(made, "read", table.pack({x = 7, y = 1}))[1], 7)
    test.eq(interpret.run(made, "read", table.pack(nil))[1], nil)
end

-- A foreign struct's construction, which the catalog records no call site
-- for, is the profile's to lower.
function M.foreignStructsAreConstructedAsTheProfileDoes()
    local source = "module pestructs\n\ncdef struct Pair\n    a: uint64\n    b: uint64\nend\n\n"
        .. "local function made(x: uint64): uint64\n    local p = Pair(x, 2ULL)\n    return p.a + p.b\nend\n\n"
        .. "export const result = made(1ULL)\n"
    local parsed = parser.parse(source, "=pestructs.nupp")
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, "=pestructs.nupp", env, {moduleName = "pestructs", strict = false})
    local input = {name = "pestructs", path = "=pestructs.nupp", parsed = parsed, diagnostics = diagnostics}
    local complete = program.compile(recordfactory.describe({input}, "pestructs"), route.profile())
    local made = assert(graphops.named(complete, "pestructs").made, "made is not built")
    graph.verify(made)
end

-- A decimal unsigned literal past the int64 range is its 64-bit word.
function M.unsignedLiteralsWrapToTheirWord()
    local source = "local function top(): uint64\n    return 9223372036854775808ULL\nend\n"
        .. "local function all(): uint64\n    return 18446744073709551615ULL\nend\n"
    local parsed = parser.parse(source, "words.nupp")
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    checker.check(parsed, "words.nupp", env, {moduleName = "words", strict = false})
    local words = coreform.desugar(parsed.root, "words.nupp")
    test.eq(interpret.run(words, "top", table.pack())[1], math.mininteger)
    test.eq(interpret.run(words, "all", table.pack())[1], -1)
end

-- `~>>` folds as the runtime's arithmetic shift: by the count's low six
-- bits, filling with the sign bit.
function M.arithmeticShiftFoldsAsTheRuntimeShifts()
    test.eq(numeric.binary("~>>", -16, 2), -4)
    test.eq(numeric.binary("~>>", 16, 2), 4)
    test.eq(numeric.binary("~>>", -1, 63), -1)
    test.eq(numeric.binary("~>>", math.mininteger, 64), math.mininteger)
    test.eq(numeric.binary("~>>", -64, 67), -8)
end

-- `//` and `%` of two `uint64` words fold as the unsigned division a run
-- makes of them, whatever their top bits, and a zero divisor is a run's.
function M.unsignedDivisionFoldsAsTheMachineDivides()
    test.eq(numeric.unsigned("//", 17, 5), 3)
    test.eq(numeric.unsigned("%", 17, 5), 2)
    test.eq(numeric.unsigned("//", -16, 2), 0x7ffffffffffffff8)
    test.eq(numeric.unsigned("%", -1, 16), 15)
    test.eq(numeric.unsigned("//", -1, 3), 0x5555555555555555)
    test.eq(numeric.unsigned("//", -1, -1), 1)
    test.eq(numeric.unsigned("//", 5, -1), 0)
    test.eq(numeric.unsigned("%", 5, -1), 5)
    test.eq(numeric.unsigned("//", math.mininteger, math.maxinteger), 1)
    test.eq(numeric.unsigned("%", math.mininteger, math.maxinteger), 1)
    test.eq(numeric.unsigned("//", -1, 1), -1)
    local ok, why = pcall(numeric.unsigned, "//", 1, 0)
    assert(not ok and tostring(why):find("unsigned division by zero", 1, true), tostring(why))
end

-- All-known interpretation of the core form answers what the core runs.
function M.interpretationAnswersTheFixture()
    local function run(name, ...)
        return interpret.run(core, name, table.pack(...))[1]
    end

    test.eq(run("pragmas", 2, 3), 10)
    test.eq(run("aliased", 4), 5)
    test.eq(run("shortened", 5), 11)
    test.eq(run("leadingZeros", 1), 63)
    test.eq(run("leadingZeros", 0), 64)
    test.eq(run("halved", -16, 2), -4)
    test.eq(run("crcStep", 1), 1996959894)
    test.eq(run("squares", 3), 90)
    test.eq(run("named", 1, false), "one")
    test.eq(run("named", 3, false), "few")
    test.eq(run("named", 4, true), "FOUR")
    test.eq(run("named", 4, false), "four")
    test.eq(run("named", 9, false), "many")
    test.eq(run("sign", "minus"), -1)
    test.eq(run("sign", "zero"), nil)
    test.eq(run("tally", {"skip", "double", "ab", "abcd"}), 13)
    test.eq(run("lookup", {a = 2}, "a"), 20)
    test.eq(run("lookup", {fallback = 7}, "b"), 7)
    test.eq(run("lookup", {}, "c"), -1)
    test.eq(run("discard", {1, 2, 3}), 6)
    test.eq(run("reassigned", 4), 12)
    test.eq(run("odds", 7), 16)
    test.eq(run("nestedYields", 1, true), 11)
    test.eq(run("nestedYields", 2, true), 13)
    test.eq(run("nestedYields", 1, false), 0)
    test.eq(run("yielded", true, 3), -7)
    test.eq(run("yielded", false, 3), 13)
    -- The table and key a do expression's value is stored at are those
    -- named before its statements assigned them.
    test.eq(run("placed"), 705)
    test.eq(run("safeField", {x = 3, y = 4}), 3)
    test.eq(run("safeField", nil), nil)
    test.eq(run("safeKey", {a = 5}, "a"), 5)
    test.eq(run("safeKey", nil, "a"), nil)
    test.eq(run("dedented"), "    one\n      two\n")
    test.eq(run("namedArea", 5), 10)
    test.eq(run("plucked", {x = 3, y = 4}), 12)
    test.eq(run("pluckedPath", {spot = {x = 3, y = 4}}), 24)
    test.eq(run("guarded", true, 1), 10)
    test.eq(run("guarded", true, 2), 20)
    test.eq(run("guarded", false, 1), -1)
    test.eq(run("knownSwitch"), 10)
    test.eq(run("summed", {1, 2}, 2), 3)
end

-- A global a plain chunk's function assigns is stored as the profile
-- stores one, and an interpretation that is not at build time writes it.
function M.globalsAreStored()
    local source = "local function put(v)\n    peSyntaxGlobal = v\nend\n"
    local parsed = parser.parse(source, "globals.lua")
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    checker.check(parsed, "globals.lua", env, {moduleName = "globals", strict = false})
    local stored = coreform.desugar(parsed.root, "globals.lua")
    local body = stored.functions[1].body
    test.eq(body[1].kind, "store")
    test.eq(body[1].global, true)
    test.eq(body[1].name, "peSyntaxGlobal")
    interpret.run(stored, "put", table.pack(7))
    test.eq(rawget(_G, "peSyntaxGlobal"), 7)
    rawset(_G, "peSyntaxGlobal", nil)
end

return M
