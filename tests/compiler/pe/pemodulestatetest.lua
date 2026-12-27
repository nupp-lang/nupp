-- Module state through the partial evaluator: every function of the core
-- guest fixture reads or writes a top-level local of its module, records the
-- core form does not declare included, and the evaluator builds each one
-- into the tagged guest graph, reading and writing the module's bindings as
-- values it holds. The core runs the fixture (tests/core/guests/run.lua,
-- case peState), whose result includes state the initializer set after the
-- reading function was defined.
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

local NAME = "nupp.core.catalogpestate"
local PATH = paths.tests .. "/core/catalog-pe-state.nupp"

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

function M.theCoreFormRefusesNoModuleState()
    for _, reasons in pairs(refused) do
        for _, why in ipairs(reasons) do
            assert(not why:find("module state", 1, true), why)
        end
    end
end

function M.everyFunctionOwnerIsBuilt()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
        end
    end
    assert(functions >= 7, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- Module state is read and written through the module's cells.
function M.stateIsReadThroughItsCells()
    graphops.hold(graphops.named(built, NAME), {"GetCell", "SetCell", "NewCell"}, {
        bump = "2 1 0",
        current = "1 0 0",
        scaled = "1 0 0",
        remember = "3 0 0",
        stepped = "1 0 0",
        boxed = "1 0 0"
    })
end

-- Module state is the initializer's: interpretation refuses it rather than
-- read what the build never ran.
function M.interpretationRefusesModuleState()
    for _, name in ipairs({"current", "stepped"}) do
        local ok, problem = pcall(interpret.run, core, name, table.pack())
        test(not ok, name)
        assert(tostring(problem):find("module state", 1, true), tostring(problem))
    end
end

return M
