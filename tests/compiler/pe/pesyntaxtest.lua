-- The statements and expressions the partial evaluator compiles last:
-- every function of the core guest fixture holds one of them (a required
-- module read as a value, a pragma, a local type alias, a short function,
-- an unsigned 64-bit literal, `~>>`), and the evaluator builds each into the
-- tagged guest graph functiongraph builds for it. The core runs the fixture
-- built both ways (tests/core/guests/run.lua, cases peSyntax and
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
