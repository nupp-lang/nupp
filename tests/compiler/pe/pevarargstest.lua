-- Varargs and multiple results through the partial evaluator: every function of the
-- core guest fixture is variadic, reads `...`, or ends a list in a call whose every
-- result the list takes, and the evaluator builds each one into the tagged guest graph,
-- reading the pack of extra arguments and spreading it. The core runs the fixture
-- (tests/core/guests/run.lua, case peVarargs), `select('#', ...)` and trailing nils
-- included.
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
local route = require("nupp.compiler.pe.route")
local graphops = require("tests.helpers.graphops")
local M = {}

local NAME = "nupp.core.catalogpevarargs"
local PATH = paths.tests .. "/core/catalog-pe-varargs.nupp"

local function checked()
    local file = assert(io.open(PATH, "rb"))
    local text = file:read("a")
    file:close()
    local parsed = parser.parse(text, PATH)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, PATH, env, {
        moduleName = NAME,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", places.line(diagnostic, parsed.source) .. ": " .. diagnostic.message)
    end

    return {name = NAME, path = PATH, parsed = parsed, diagnostics = diagnostics}
end

local input = checked()
local refused = {}
local core = coreform.desugar(input.parsed.root, PATH, refused)
local built = program.compile(recordfactory.describe({input}, NAME), route.profile())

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
    assert(functions >= 16, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- Each `...` value is an index of the pack, which the last parameter is, and each
-- spread a library call or a call whose last argument the pack is.
function M.thePackIsIndexedAndSpread()
    local graphs = graphops.named(built, NAME)
    graphops.hold(graphs, {"GetIdx", "LibCall", "invoke"}, {
        count = "1 0 0",
        firstOf = "1 0 0",
        one = "1 0 0",
        pair = "2 0 0",
        all = "0 0 0",
        prefixed = "0 0 0",
        sum = "3 3 0",
        forward = "0 0 2",
        from = "0 1 1",
        named = "1 1 0",
        ones = "0 0 0"
    })
    local parameters = {count = 1, firstOf = 1, one = 1, pair = 1, all = 1, prefixed = 2, sum = 1, from = 2}
    for name, count in pairs(parameters) do
        test.eq(graphs[name].nparams, count, name .. " parameters")
    end
end

-- A call of a variadic function whose arguments are known is interpreted,
-- so the arguments that fill `digits`' and `only`'s parameters fold.
function M.knownVariadicCallsFold()
    test.eq(graphops.count(graphops.named(built, NAME).spread, "invoke"), 3, "spread's calls")
end

-- All-known interpretation of the core form answers what the core runs.
function M.interpretationAnswersTheFixture()
    local function run(name, ...)
        return interpret.run(core, name, table.pack(...))
    end

    test.eq(run("count").n, 1)
    test.eq(run("count")[1], 0)
    test.eq(run("count", nil)[1], 1)
    test.eq(run("count", 1, nil, nil)[1], 3)
    test.eq(run("firstOf")[1], -1)
    test.eq(run("firstOf", 4, 5)[1], 4)
    local one = run("one", 1, 2, 3)
    test.eq(one.n, 1)
    test.eq(one[1], 1)
    local pair = run("pair", 5)
    test.eq(pair.n, 2)
    test.eq(pair[1], 5)
    test.eq(pair[2], nil)
    test.eq(run("all", 1, nil).n, 2)
    test.eq(run("all").n, 0)
    local prefixed = run("prefixed", 3, 4, 5)
    test.eq(prefixed.n, 3)
    test.eq(prefixed[1] * 100 + prefixed[2] * 10 + prefixed[3], 3045)
    test.eq(run("sum", 1, 2, 3)[1], 4006)
    test.eq(run("forward", 1, 2)[1], 303003)
    test.eq(run("from", 2, 1, 2, 3)[1], 2)
    test.eq(run("named", 1, 2, 3)[1], 303)
    test.eq(run("named")[1], 0)
    test.eq(run("adder", 100)[1](5, 6, nil), 135)
    test.eq(run("spread")[1], 15120210)
end

return M
