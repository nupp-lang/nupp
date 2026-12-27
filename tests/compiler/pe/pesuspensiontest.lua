-- Coroutines through the partial evaluator: every function owner of the core
-- guest fixture, the closures each coroutine runs among them, is built by the
-- evaluator; the program verifies whole, and interpretation of its core form
-- answers what the core runs (tests/core/guests/run.lua, case peSuspension).
-- A guest graph never inlines a call that may park,
-- so each park leaves the logical frames an uninlined run would.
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

local NAME = "nupp.core.catalogpesuspension"
local PATH = paths.tests .. "/core/catalog-pe-suspension.nupp"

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

-- `coroutine` is the checker's projection of the runtime's coroutine module,
-- which a program reads through its extension and the library table: both
-- held here as the build holds them, with no members the graphs read.
local function stub(name, text)
    local path = "=" .. name .. ".nupp"
    local parsed = parser.parse("module " .. name .. "\n" .. text, path)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, path, env, {moduleName = name, strict = false})
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", diagnostic.message)
    end

    return {name = name, path = path, parsed = parsed, diagnostics = diagnostics}
end

local base = stub("nupp.runtime.libraryvalues", "export const functions = {coroutine = {}}")
local extension = stub("nupp.runtime.luacoroutine", "export const value: table = {}")

local input = checked()
local core = coreform.desugar(input.parsed.root, PATH)
local built = program.compile(recordfactory.describe({base, extension, input}, NAME), route.profile())

function M.everyFunctionOwnerIsBuilt()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
        end
    end
    assert(functions >= 9, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- A call that may park stays a call: `relay`, which yields, is called from
-- the coroutine's body rather than inlined into it.
function M.parkingCallsStayCalls()
    graphops.hold(graphops.named(built, NAME), {"invoke"}, {
        ["<function 10>"] = "0",
        ["<function 12>"] = "0",
        ["<function 4>"] = "0",
        ["<function 8>"] = "2",
        drained = "2",
        failing = "1",
        inside = "2",
        pingpong = "1",
        relay = "0",
        squares = "1"
    })
end

-- All-known interpretation of the core form answers what the core runs.
function M.interpretationAnswersTheFixture()
    local function run(name, ...)
        return interpret.run(core, name, table.pack(...))[1]
    end

    test.eq(run("drained", 4), 30)
    test.eq(run("pingpong"), 860)
    test.eq(run("failing"), "1:false:stopped:dead")
    test.eq(run("inside"), true)
end

return M
