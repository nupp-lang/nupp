-- Casts, conditional and coalescing expressions, parameter modes, generic
-- functions and records another module declares, through the partial
-- evaluator: every function owner of the core guest fixture is built by the
-- evaluator into the tagged guest graph, the program verifies whole, and
-- interpretation of its core form answers what the core runs. The core runs
-- the fixture (tests/core/guests/run.lua, case peCasts).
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

local SHAPES = {name = "nupp.core.catalogpecastsshapes", path = paths.tests .. "/core/catalog-pe-casts-shapes.nupp"}
local ENTRY = {name = "nupp.core.catalogpecasts", path = paths.tests .. "/core/catalog-pe-casts.nupp"}

-- The fixture's two modules, checked in order, the shapes first.
local function checked()
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local declared = env.ensureProjectIndex(env).declaredModules
    local out = {}
    for index, source in ipairs({SHAPES, ENTRY}) do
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

local inputs = checked()
local core = coreform.desugar(inputs[2].parsed.root, ENTRY.path)
local built = program.compile(recordfactory.describe(inputs, ENTRY.name), route.profile())

function M.everyFunctionOwnerIsBuilt()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == ENTRY.name then
            functions = functions + 1
        end
    end
    assert(functions >= 10, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- A construction of another module's record makes one table, and one more for
-- each table default.
function M.foreignConstructionsMakeTheirTables()
    local graphs = graphops.named(built, ENTRY.name)
    graphops.hold(graphs, {"NewTable"}, {made = "6", built = "4", banked = "2"})
end

-- All-known interpretation of the core form answers what the core runs.
function M.interpretationAnswersTheFixture()
    local function run(name, ...)
        return interpret.run(core, name, table.pack(...))[1]
    end

    test.eq(run("widened", 41), 42)
    test.eq(run("folded"), 40)
    test.eq(run("either", 3, 9), 30)
    test.eq(run("either", nil, 9), 91)
    test.eq(run("first", {"z", "y"}), "z")
    test.eq(run("banked"), 90355)
    test.eq(run("built"), 3712)
    test.eq(run("tallied"), 15)
    test.eq(run("summed", 4, nil), 1004)
    test.eq(run("summed", 3, 2), 603)
end

-- A cast of a known value folds with it: `folded`'s graph multiplies nothing.
function M.knownCastsFold()
    test.eq(graphops.count(graphops.named(built, ENTRY.name).folded, "Mul"), 0)
end

return M
