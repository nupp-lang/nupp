-- Closures, captures, errors and metamethods through the partial evaluator:
-- every function owner of the core guest fixture, nested ones included, is
-- built by the evaluator into the tagged guest graph, the program verifies
-- whole, and interpretation of its core form answers what the core runs.
-- The core runs the fixture (tests/core/guests/run.lua, case peClosures).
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

local NAME = "nupp.core.catalogpeclosures"
local PATH = paths.tests .. "/core/catalog-pe-closures.nupp"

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
-- The catalog first, as the build describes a program before it routes it
-- (`route`): describing gives a function statement that names a local
-- declared before it that local's declaration, which the core form reads.
local catalog = recordfactory.describe({input}, NAME)
local core = coreform.desugar(input.parsed.root, PATH)
local built = program.compile(catalog, route.profile())

function M.everyFunctionOwnerIsBuilt()
    local functions, nested = 0, 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
            if owner.parent ~= nil and built.catalog.owners[owner.parent + 1].kind == "function" then
                nested = nested + 1
            end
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

-- A captured variable something writes is shared through a cell, and one only
-- read is copied in.
function M.writtenCapturesAreCells()
    graphops.hold(graphops.named(built, NAME), {"NewCell", "GetCell", "SetCell", "Closure"}, {
        adder = "1 0 0 1",
        counter = "1 0 0 1",
        factorial = "1 1 1 1",
        tally = "1 1 0 1",
        guarded = "2 3 0 1",
        ordered = "2 3 1 2",
        inner = "2 1 0 1",
        metered = "1 4 0 2"
    })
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
