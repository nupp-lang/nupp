-- Numeric and generic loops over values not known until run time, through the partial
-- evaluator: every function owner of the core guest fixture is built by the evaluator,
-- the tagged profile settling each loop's mode, direction and end tests, or how it
-- iterates; the program verifies whole, its loops are no larger than functiongraph's,
-- and interpretation of its core form answers what the core runs
-- (tests/core/guests/run.lua, cases peLoops and peLoopsLowered).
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
local tagged = require("nupp.compiler.vm.taggedprofile")
local M = {}

local NAME = "nupp.core.catalogpeloops"
local PATH = paths.tests .. "/core/catalog-pe-loops.nupp"

local function checked()
    local file = assert(io.open(PATH, "rb"))
    local text = file:read("a")
    file:close()
    local parsed = parser.parse(text, PATH)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, PATH, env, {
        moduleName = NAME,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
    end

    return {name = NAME, path = PATH, parsed = parsed, diagnostics = diagnostics}
end

local input = checked()
local core = coreform.desugar(input.parsed.root, PATH)
local evaluated = {}
local built = program.compile(
    recordfactory.describe({input}, NAME),
    evaluate.programProfile(core, {module = NAME, path = PATH}, evaluated)
)

local function byName(complete)
    local out = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            out[owner.name] = complete.graphs[index]
        end
    end

    return out
end

local function size(g)
    local n = 0
    for _, block in ipairs(g.blocks) do
        n = n + #block.op
    end

    return n
end

function M.everyFunctionOwnerIsBuiltByTheEvaluator()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
            test.eq(evaluated[owner.id], true, owner.name .. ": " .. tostring(evaluated[owner.id]))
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

-- Each loop's graph is no larger than functiongraph's for the same function.
function M.loopsAreNoLargerThanFunctiongraphs()
    local lowered = byName(program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8)))
    local mine = byName(built)
    for _, name in ipairs({
        "sum",
        "countdown",
        "halves",
        "odd",
        "kept",
        "edge",
        "none",
        "listed",
        "keyed",
        "iterated",
        "strided",
        "falling",
        "leaping"
    }) do
        assert(
            size(mine[name]) <= size(lowered[name]),
            name .. ": " .. size(mine[name]) .. " > " .. size(lowered[name])
        )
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
-- step's sign or of zero is left in the graph, which functiongraph keeps.
function M.knownStepsLeaveOneDirection()
    local lowered = byName(program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8)))
    local mine = byName(built)
    for _, name in ipairs({"strided", "falling", "leaping"}) do
        assert(
            size(mine[name]) < size(lowered[name]),
            name .. ": " .. size(mine[name]) .. " >= " .. size(lowered[name])
        )
    end
end

return M
