-- Closures, captures, errors and metamethods through the partial evaluator:
-- every function owner of the core guest fixture, nested ones included, is
-- built by the evaluator into the tagged guest graph, the program verifies
-- whole, and interpretation of its core form answers what the core runs.
-- The core runs the fixture built both ways (tests/core/guests/run.lua,
-- cases peClosures and peClosuresLowered) and holds both to one result.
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

local NAME = "nupp.core.catalogpeclosures"
local PATH = paths.tests .. "/core/catalog-pe-closures.nupp"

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
-- The catalog first, as the build describes a program before it routes it
-- (`route`): describing gives a function statement that names a local
-- declared before it that local's declaration, which the core form reads.
local catalog = recordfactory.describe({input}, NAME)
local core = coreform.desugar(input.parsed.root, PATH)
local evaluated = {}
local built = program.compile(catalog, evaluate.programProfile(core, {module = NAME, path = PATH}, evaluated))

function M.everyFunctionOwnerIsBuiltByTheEvaluator()
    local functions, nested = 0, 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
            if owner.parent ~= nil and built.catalog.owners[owner.parent + 1].kind == "function" then
                nested = nested + 1
            end
            test.eq(evaluated[owner.id], true, owner.name .. ": " .. tostring(evaluated[owner.id]))
        end
    end
    assert(functions >= 25, "the fixture's functions: " .. functions)
    assert(nested >= 16, "the closures the fixture's functions make: " .. nested)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- Captures make the cells and closures functiongraph makes for the same
-- program: a variable something writes is shared through a cell, one only
-- read is copied in.
function M.capturesMakeWhatFunctiongraphMakes()
    local lowered = program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8))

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

    local evaluatedGraphs, loweredGraphs = byName(built), byName(lowered)
    for _, name in ipairs({"adder", "counter", "factorial", "tally", "guarded", "ordered", "inner", "metered"}) do
        for _, op in ipairs({"NewCell", "GetCell", "SetCell", "Closure"}) do
            test.eq(count(evaluatedGraphs[name], op), count(loweredGraphs[name], op), name .. " " .. op)
        end
    end
    test.eq(count(evaluatedGraphs.counter, "NewCell"), 1, "count's cell")
    test.eq(count(evaluatedGraphs.factorial, "NewCell"), 1, "go captures itself")
end

-- All-known interpretation of the core form answers what the core runs,
-- raises and their order included.
function M.interpretationAnswersTheFixture()
    local function run(name, ...)
        return interpret.run(core, name, table.pack(...))[1]
    end

    test.eq(run("factorial", 5), 120)
    test.eq(run("guarded", false), "a,b,ok")
    test.eq(run("guarded", true), "a,stop")
    test.eq(run("ordered"), "call,first,second,second failed")
    test.eq(run("inner"), 42)
    test.eq(run("metered", 3, 4), 14)
    test.eq(interpret.run(core, "adder", table.pack(5))[1](1), 6)
    local next = interpret.run(core, "counter", table.pack(10))[1]
    test.eq(next(), 11)
    test.eq(next(), 12)
end

-- Module state is the initializer's: interpretation refuses it rather than
-- read what the build never ran.
function M.interpretationRefusesModuleState()
    local ok, problem = pcall(interpret.run, core, "tally", table.pack(2))
    test(not ok)
    assert(tostring(problem):find("module state", 1, true), tostring(problem))
end

return M
