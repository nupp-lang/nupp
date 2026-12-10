-- Module state through the partial evaluator: every function of the core
-- guest fixture reads or writes a top-level local of its module, records the
-- core form does not declare included, and the evaluator builds each one
-- into the tagged guest graph, reading and writing the module's bindings as
-- functiongraph does. The core runs the fixture built both ways
-- (tests/core/guests/run.lua, cases peState and peStateLowered) and holds
-- both to one result, which includes state the initializer set after the
-- reading function was defined.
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

local NAME = "nupp.core.catalogpestate"
local PATH = paths.tests .. "/core/catalog-pe-state.nupp"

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
local refused = {}
local core = coreform.desugar(input.parsed.root, PATH, refused)
local evaluated = {}
local built = program.compile(
    recordfactory.describe({input}, NAME),
    evaluate.programProfile(core, {module = NAME, path = PATH}, evaluated)
)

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

local function count(g, op)
    local n = 0
    for _, block in ipairs(g.blocks) do
        for _, name in ipairs(block.op) do
            if name == op then
                n = n + 1
            end
        end
    end

    return n
end

function M.theCoreFormRefusesNoModuleState()
    for _, reasons in pairs(refused) do
        for _, why in ipairs(reasons) do
            assert(not why:find("module state", 1, true), why)
        end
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
    assert(functions >= 7, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- Module state is read and written through the cells and values
-- functiongraph makes for the same program.
function M.stateIsReadAsFunctiongraphReadsIt()
    local lowered = byName(program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8)))
    local evaluatedGraphs = byName(built)
    for _, name in ipairs({"bump", "current", "scaled", "remember", "stepped", "boxed"}) do
        for _, op in ipairs({"GetCell", "SetCell", "NewCell"}) do
            test.eq(count(evaluatedGraphs[name], op), count(lowered[name], op), name .. " " .. op)
        end
    end
    assert(count(evaluatedGraphs.bump, "SetCell") >= 1, "bump writes count through its cell")
    assert(count(evaluatedGraphs.scaled, "GetCell") >= 1, "scaled reads what the initializer set later")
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
