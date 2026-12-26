-- Numeric and generic loops over values not known until run time, through
-- the partial evaluator: every function owner of the core guest fixture is
-- built by the evaluator, the tagged profile settling each loop's mode,
-- direction and end tests, or how it iterates; the program verifies whole,
-- its loops are no larger than the sizes recorded here, and interpretation of
-- its core form answers what the core runs (tests/core/guests/run.lua, case
-- peLoops).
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

local NAME = "nupp.core.catalogpeloops"
local PATH = paths.tests .. "/core/catalog-pe-loops.nupp"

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
local core = coreform.desugar(input.parsed.root, PATH)
local built = program.compile(recordfactory.describe({input}, NAME), route.profile())

local function size(g)
    local n = 0
    for _, block in ipairs(g.blocks) do
        n = n + #block.op
    end

    return n
end

function M.everyFunctionOwnerIsBuilt()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
        end
    end
    assert(functions >= 15, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- How many operations each loop's graph may hold.
local SIZES = {
    sum = 8,
    countdown = 14,
    halves = 7,
    odd = 14,
    kept = 25,
    edge = 10,
    none = 11,
    listed = 15,
    keyed = 13,
    iterated = 13,
    strided = 24,
    falling = 27,
    leaping = 21
}

function M.loopsStayNoLargerThanRecorded()
    local graphs = graphops.named(built, NAME)
    for name, limit in pairs(SIZES) do
        assert(size(graphs[name]) <= limit, name .. ": " .. size(graphs[name]) .. " > " .. limit)
    end
end

-- All-known interpretation of the core form answers what the core runs.
function M.interpretationAnswersTheFixture()
    local function run(name, ...)
        return interpret.run(core, name, table.pack(...))[1]
    end

    test.eq(run("sum", 10), 55)
    test.eq(run("countdown", 4), 4321)
    test.eq(run("halves", 2.0), 5.0)
    test.eq(run("odd", 20), 16)
    test.eq(run("kept", 3), 123)
    test.eq(run("edge", math.maxinteger - 2), 3)
    test.eq(run("none", 5), 0)
    test.eq(run("listed", {5, 6, 7}), 38)
    test.eq(run("keyed", {a = 1, bb = 2, ccc = 3}), 14)
    test.eq(run("iterated", 4), 134)
    test.eq(run("strided", 10), 1480)
    test.eq(run("falling", 7), 7531)
    test.eq(run("leaping", math.maxinteger - 3), 2)
    local ok, problem = pcall(run, "stalled", 3)
    assert(not ok and tostring(problem):find("'for' step is zero", 1, true), tostring(problem))
end

-- A step the evaluator knows settles the loop's direction: no test of the
-- step's sign or of zero is left in the graph.
function M.knownStepsLeaveOneDirection()
    graphops.hold(graphops.named(built, NAME), {"branch", "Lt", "Le", "Eq"}, {
        strided = "4 1 2 0",
        falling = "4 3 0 0",
        leaping = "3 1 2 0"
    })
end

return M
