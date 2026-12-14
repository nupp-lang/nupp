-- The statements and expressions the partial evaluator compiles last: every function of
-- the core guest fixture holds one of them (a required module read as a value, a
-- pragma, a local type alias, a short function, an unsigned 64-bit literal, `~>>`, an
-- optional read or call, an interpolated or dedented string, a comptime block, plucked
-- arguments, a switch, do or or-exit expression among other operands), and the
-- evaluator builds each into the tagged guest graph functiongraph builds for it. The
-- core runs the fixture built both ways (tests/core/guests/run.lua, cases peSyntax and
-- peSyntaxLowered) and holds both to one result.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local recordfactory = require("helpers.recordfactory")
local paths = require("helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local contracts = require("nupp.compiler.vm.coregraphcontracts")
local semantic = require("nupp.compiler.vm.coregraphverify")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")
local evaluate = require("nupp.compiler.pe.evaluate")
local numeric = require("nupp.compiler.pe.numeric")
local tagged = require("nupp.compiler.vm.taggedprofile")
local corepiece = require("nupp.compiler.vm.corepiece")
local route = require("nupp.compiler.pe.route")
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
        test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
        local diagnostics, moduleType = checker.check(parsed, source.path, env, {
            moduleName = source.name,
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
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
        test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
        local diagnostics, moduleType = checker.check(parsed, source.path, env, {
            moduleName = source.name,
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
        end
        declared[source.name] = true
        env.loaded[source.name] = {type = moduleType, exports = parsed.moduleExports}
        out[index] = {name = source.name, path = source.path, parsed = parsed, diagnostics = diagnostics}
    end

    return out
end

-- The piece the real build makes of module `name` of `sources`, routed.
local function pieceOf(sources, name)
    for _, made in ipairs(
        corepiece.compile(recordfactory.describe(sources, name), tagged.forVersion(corepiece.VERSION))
    ) do
        if made.module.name == name then
            return made
        end
    end
    error("no piece for " .. name)
end

-- Every owner of `piece` is the evaluator's: its route summary reports no
-- function and no initializer through functiongraph.
local function routedWhole(piece, label)
    local summary = route.summary(label, {piece})
    local first = summary.reasons[1]
    test.eq(summary.functiongraph, 0, label .. ": " .. tostring(first and first.reason))
    test.eq(summary.initializersFunctiongraph, 0, label .. ": " .. tostring(first and first.reason))
    test.eq(summary.initializersEvaluator, 1, label)

    return summary
end

local inputs = checked()
-- The catalog makes a switch's type tests, which the core form reads, so
-- the program is described first.
local described = recordfactory.describe(inputs, NAME)
local refused = {}
local core = coreform.desugar(inputs[2].parsed.root, PATH, refused)
local evaluated = {}
local built = program.compile(described, evaluate.programProfile(core, {module = NAME, path = PATH}, evaluated))
local lowered = program.compile(recordfactory.describe(checked(), NAME), tagged.forVersion(8))

-- The graphs of the fixture's functions by name.
local function byName(complete)
    local out = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            out[owner.name] = complete.graphs[index]
        end
    end

    return out
end

-- How many of graph `g`'s operations are `op`, a terminator counted by kind.
local function count(g, op)
    local n = 0
    for _, block in ipairs(g.blocks) do
        for _, name in ipairs(block.op) do
            if name == op then
                n = n + 1
            end
        end
        if block.term and block.term.kind == op then
            n = n + 1
        end
    end

    return n
end

function M.theCoreFormRefusesNothing()
    for _, reasons in pairs(refused) do
        error(reasons[1])
    end
end

function M.everyFunctionOwnerIsBuiltByTheEvaluator()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
            test.eq(evaluated[owner.id], true, owner.name .. ": " .. tostring(evaluated[owner.id]))
        end
    end
    assert(functions >= 8, "the fixture's functions: " .. functions)
end

-- As the real build makes the module's piece, every function's graph is
-- the evaluator's and passes the gates functiongraph's does.
function M.everyFunctionPassesTheBuildsGates()
    local piece
    for _, made in ipairs(
        corepiece.compile(recordfactory.describe(checked(), NAME), tagged.forVersion(corepiece.VERSION))
    ) do
        if made.module.name == NAME then
            piece = made
        end
    end
    assert(piece, "the module's piece")
    for at, owner in ipairs(piece.owners) do
        local route = piece.routes[at]
        if route ~= false then
            test.eq(
                route,
                true,
                tostring(owner.key) .. ": " .. (type(route) == "table" and table.concat(route, "; ") or tostring(route))
            )
        end
    end
end

-- The fixture's route summary, as a build records it, reports nothing
-- through functiongraph.
function M.theRouteSummaryReportsNoFunctiongraph()
    local summary = routedWhole(pieceOf(checked(), NAME), "peSyntax")
    assert(summary.evaluator >= 50, "the fixture's functions: " .. summary.evaluator)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- Each function requires what functiongraph's graph of it does, and calls
-- and reads no more.
function M.functionsCallAsFunctiongraphsDo()
    local mine, theirs = byName(built), byName(lowered)
    for name, g in pairs(theirs) do
        assert(mine[name] ~= nil, name .. " is built")
        test.eq(count(mine[name], "Require"), count(g, "Require"), name .. " Require")
        for _, op in ipairs({"LibCall", "invoke", "GetIdx", "SetIdx"}) do
            local made, theirs = count(mine[name], op), count(g, op)
            assert(made <= theirs, name .. " " .. op .. ": " .. made .. " over " .. theirs)
        end
    end
end

-- Arguments plucked from a dotted path read the path once, before its
-- fields, as functiongraph's operands stage them.
function M.pluckedPathsAreReadOnce()
    local mine, theirs = byName(built), byName(lowered)
    test.eq(count(theirs.pluckedPath, "GetIdx"), 3)
    test.eq(count(mine.pluckedPath, "GetIdx"), 3)
end

-- The operations each construct among other operands becomes are those
-- functiongraph makes of it, block for block.
function M.operandsAreBuiltAsFunctiongraphBuildsThem()
    local mine, theirs = byName(built), byName(lowered)
    for _, name in ipairs({
        "safeField",
        "safeKey",
        "safeComputed",
        "safeCalled",
        "safeSummed",
        "safeClosed",
        "safeEffects",
        "safeResults",
        "interpolated",
        "dedented",
        "folded",
        "namedArea",
        "plucked",
        "pluckedPath",
        "guarded",
        "exits"
    }) do
        test.eq(#mine[name].blocks, #theirs[name].blocks, name .. " blocks")
        for _, op in ipairs({"LibCall", "invoke", "GetIdx", "branch", "Eq"}) do
            test.eq(count(mine[name], op), count(theirs[name], op), name .. " " .. op)
        end
    end
    -- An optional read tests its receiver once, as the profile's `isNil`.
    for _, name in ipairs({"safeField", "safeKey", "safeComputed"}) do
        test.eq(count(mine[name], "Not"), count(theirs[name], "Not"), name .. " Not")
        test.eq(count(mine[name], "Nil"), count(theirs[name], "Nil"), name .. " Nil")
    end
end

-- A sendable literal the catalog outlined, its definition at the module's
-- level and an export handed to a call are the worker lanes' to make, as
-- the profile makes them: the evaluator builds each owner, and each calls
-- the lanes as functiongraph's graph of it does.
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

    local function sources()
        return checkedSources({
            {name = "nupp.runtime.workerlanes", path = "=workerlanes.nupp", text = LANES},
            {name = "pesendablejobs", path = "=pesendablejobs.nupp", text = JOBS},
            {name = "pesendable", path = "=pesendable.nupp", text = ENTRY}
        })
    end

    local summary = routedWhole(pieceOf(sources(), "pesendable"), "pesendable")
    test.eq(summary.evaluator, 5)
    local routed = program.compile(recordfactory.describe(sources(), "pesendable"), route.profile(tagged.forVersion(8)))
    local plain = program.compile(recordfactory.describe(sources(), "pesendable"), tagged.forVersion(8))
    local sites = 0
    for index, owner in ipairs(plain.catalog.owners) do
        if owner.scope.name == "pesendable" then
            local mine, theirs = routed.graphs[index], plain.graphs[index]
            graph.verify(mine)
            test.eq(#mine.blocks, #theirs.blocks, tostring(owner.name) .. " blocks")
            for _, op in ipairs({"LibCall", "invoke", "GetIdx", "Closure"}) do
                test.eq(count(mine, op), count(theirs, op), tostring(owner.name) .. " " .. op)
            end
            sites = sites + count(mine, "invoke")
        end
    end
    -- Two definitions, two sites and an export named, besides the calls.
    assert(sites >= 5, "the lanes' calls: " .. sites)
end

-- An or-exit among other operands whose operand is known branches as it is
-- written, so the operands after it are built on a path that runs.
function M.aKnownOrExitAmongOperandsStillBranches()
    local source = "module peknownexit\n\nlocal function area(x: integer, y: integer): integer\n"
        .. "    return x * y\nend\n\nlocal function stays(): integer?\n    local some: integer? = 5\n\n"
        .. "    return area(2, some or return)\nend\n\nexport const result = stays()\n"
    local function sources()
        return checkedSources({{name = "peknownexit", path = "=peknownexit.nupp", text = source}})
    end

    routedWhole(pieceOf(sources(), "peknownexit"), "peknownexit")
    local routed = program.compile(
        recordfactory.describe(sources(), "peknownexit"),
        route.profile(tagged.forVersion(8))
    )
    for index, owner in ipairs(routed.catalog.owners) do
        if owner.name == "stays" then
            test.eq(count(routed.graphs[index], "branch"), 1)
        end
    end
    semantic.semantic(contracts.normalize(routed, 8))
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
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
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
-- for, is the profile's to lower, as functiongraph lowers it.
function M.foreignStructsAreConstructedAsTheProfileDoes()
    local source = "module pestructs\n\ncdef struct Pair\n    a: uint64\n    b: uint64\nend\n\n"
        .. "local function made(x: uint64): uint64\n    local p = Pair(x, 2ULL)\n    return p.a + p.b\nend\n\n"
        .. "export const result = made(1ULL)\n"
    local parsed = parser.parse(source, "=pestructs.nupp")
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, "=pestructs.nupp", env, {moduleName = "pestructs", strict = false})
    local input = {name = "pestructs", path = "=pestructs.nupp", parsed = parsed, diagnostics = diagnostics}
    for _, made in ipairs(
        corepiece.compile(recordfactory.describe({input}, "pestructs"), tagged.forVersion(corepiece.VERSION))
    ) do
        if made.module.name == "pestructs" then
            for at, owner in ipairs(made.owners) do
                if made.routes[at] ~= false then
                    test.eq(made.routes[at], true, tostring(owner.key))
                end
            end
        end
    end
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
