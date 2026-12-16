-- Coroutines through the partial evaluator: every function owner of the core
-- guest fixture, the closures each coroutine runs among them, is built by the
-- evaluator; the program verifies whole, and interpretation of its core form
-- answers what the core runs (tests/core/guests/run.lua, cases peSuspension
-- and peSuspensionLowered). A guest graph never inlines a call that may park,
-- so each park leaves the logical frames an uninlined run would.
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

local NAME = "nupp.core.catalogpesuspension"
local PATH = paths.tests .. "/core/catalog-pe-suspension.nupp"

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

-- `coroutine` is the checker's projection of the runtime's coroutine module,
-- which a program reads through its extension and the library table: both
-- held here as the build holds them, with no members the graphs read.
local function stub(name, text)
    local path = "=" .. name .. ".nupp"
    local parsed = parser.parse("module " .. name .. "\n" .. text, path)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, path, env, {moduleName = name, strict = false})
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", diagnostic.msg)
    end

    return {name = name, path = path, parsed = parsed, diagnostics = diagnostics}
end

local base = stub("nupp.runtime.libraryvalues", "export const functions = {coroutine = {}}")
local extension = stub("nupp.runtime.luacoroutine", "export const value: table = {}")

local input = checked()
local core = coreform.desugar(input.parsed.root, PATH)
local evaluated = {}
local built = program.compile(
    recordfactory.describe({base, extension, input}, NAME),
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

function M.everyFunctionOwnerIsBuiltByTheEvaluator()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
            test.eq(evaluated[owner.id], true, owner.name .. ": " .. tostring(evaluated[owner.id]))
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
-- the coroutine's body rather than inlined into it, in the evaluator's graph
-- as in functiongraph's.
function M.parkingCallsStayCalls()
    local lowered = byName(
        program.compile(recordfactory.describe({base, extension, checked()}, NAME), tagged.forVersion(8))
    )
    local mine = byName(built)

    local function calls(g)
        local n = 0
        for _, block in ipairs(g.blocks) do
            n = n + (block.term and block.term.kind == "invoke" and 1 or 0)
        end

        return n
    end

    local found = 0
    for name, g in pairs(mine) do
        if lowered[name] ~= nil then
            test.eq(calls(g), calls(lowered[name]), name)
            found = found + 1
        end
    end
    assert(found >= 8, "the fixture's functions: " .. found)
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
