-- Closures, captures, errors and metamethods through the partial evaluator:
-- every function owner of the core guest fixture, nested ones included, is
-- built by the evaluator into the tagged guest graph, and the program verifies
-- whole.
-- The core runs the fixture (tests/core/guests/run.nupp, case peClosures).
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
-- read is copied in. A function that names itself reads its own closure from its frame.
function M.writtenCapturesAreCells()
    graphops.hold(graphops.named(built, NAME), {"NewCell", "GetCell", "SetCell", "Closure"}, {
        adder = "0 0 0 1",
        counter = "1 0 0 1",
        factorial = "0 0 0 1",
        tally = "0 0 0 1",
        guarded = "0 0 0 1",
        ordered = "0 0 0 2",
        inner = "1 1 0 1",
        metered = "0 0 0 2"
    })
end

return M
