-- The tagged profile's guarded operations and library loops through the
-- partial evaluator. The fixture covers table.sort's loop, calls through
-- the pattern library, a numeric loop's zero-step refusal, an exact integer
-- chain's fallback, and the evaluator builds each one into the tagged
-- guest graph. The core runs the fixture (tests/core/guests/run.lua, case
-- peTaggedHooks).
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
local guest = require("nupp.compiler.pe.guest")
local tagged = require("nupp.compiler.vm.taggedprofile")
local route = require("nupp.compiler.pe.route")
local graphops = require("helpers.graphops")
local M = {}

local NAME = "nupp.core.catalogpetaggedhooks"
local PATH = paths.tests .. "/core/catalog-pe-tagged-hooks.nupp"

local function checked(name, path, text)
    local parsed = parser.parse(text, path)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, path, env, {
        moduleName = name,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
    end

    return {name = name, path = path, parsed = parsed, diagnostics = diagnostics}
end

local file = assert(io.open(PATH, "rb"))
local input = checked(NAME, PATH, file:read("a"))
file:close()
-- The program resolves gsub through the library table. Only the module
-- binding is needed to build its callers. The guest runs the real library.
local library = checked(
    "nupp.runtime.libraryvalues",
    "=libraryvalues.nupp",
    [[
module nupp.runtime.libraryvalues
export const functions: {[string]: any} = {}
]]
)
local refused = {}
local core = coreform.desugar(input.parsed.root, PATH, refused)
local built = program.compile(recordfactory.describe({library, input}, NAME), route.profile())

-- How many of graph `g`'s blocks a later block jumps back to.
local function backEdges(g)
    local n = 0
    for index, block in ipairs(g.blocks) do
        for _, edge in ipairs(block.term and block.term.edges or {}) do
            if edge.target <= index then
                n = n + 1
            end
        end
    end

    return n
end

function M.theCoreFormRefusesNothing()
    for _, reasons in pairs(refused) do
        error(reasons[1])
    end
end

function M.everyFunctionOwnerIsBuilt()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
        end
    end
    assert(functions >= 6, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- Sort still builds a comparator loop. Substitution calls the pattern
-- library once, passing a closure for the function replacements.
function M.libraryLoopsGoRound()
    local graphs = graphops.named(built, NAME)
    test.eq(backEdges(graphs.descending), 1, "sort back edge")
    for _, name in ipairs({"upper", "renamed", "digits"}) do
        test.eq(backEdges(graphs[name]), 0, name .. " delegates the loop to the matcher")
    end
    graphops.hold(graphs, {"LibCall", "GetIdx", "SetIdx", "invoke", "Closure"}, {
        descending = "3 6 4 1 1",
        upper = "0 2 0 1 1",
        renamed = "0 2 0 1 0",
        digits = "0 2 0 1 1"
    })
end

-- A guarded operation branches: the zero step's refusal and the exact chain's
-- fallback in the closure each run on one arm.
function M.guardedOperationsBranch()
    local graphs = graphops.named(built, NAME)
    graphops.hold(graphs, {"LibCall", "invoke"}, {stepped = "1 0", advance = "1 0"})
    for _, name in ipairs({"stepped", "advance"}) do
        assert(graphops.count(graphs[name], "branch") > 0, name .. " branches")
    end
end

-- Outside a function that acquires cleanups, a fresh result tracks nothing
-- and no call continues past a failure.
function M.cleanupHooksNeedAFunctionThatAcquiresCleanups()
    local ev = {g = {}, b = {}, options = {}}
    local ctx = guest.context(ev, {}, {}, function()
    end)
    test.eq(ctx.trackTemporary({}, 1), nil)
    local ok, problem = pcall(ctx.afterCall, {}, nil, 1)
    test.eq(ok, false)
    assert(problem:find("acquires cleanups", 1, true), problem)
end

-- `if x = e then` whose `e` the target never answers (`simd.vectors` where
-- no vector unit is): the evaluator evaluates `e`, with its arguments, and
-- builds neither the test nor the arm, whose closure and method call have
-- no checked owner.
function M.aBindingTheTargetNeverAnswersIsNotBuilt()
    local chunk = require("nupp.compiler.vm.corechunk")
    local source = [[module scalarcapability
local array = table.Array
local simd = require("simd")
local calls: integer = 0
local function lanes(): 4
    calls = calls + 1
    return 4
end
local function guarded(first: boolean): integer
    if first then
        return 11
    elseif species = simd.vectors(array.uint8, lanes()) then
        local function absent(): integer return 7 end
        local block = species:splat(123)
        if (block == 123):any() then return absent() end
    else
        local species = 3
        return calls
    end
    return 0
end
local function plain(n: integer): integer
    if species = simd.vectors(array.uint8) then
        local block = species:splat(n)
        if (block == 123):any() then return 7 end
    end
    return n
end
export const result = guarded(false) + plain(2)
]]

    local catalog = assert(chunk.describeModule(source, "scalar-capability.nupp"))
    local graphs = {}
    local complete = program.compile(catalog, route.profile())
    for index, owner in ipairs(catalog.owners) do
        if owner.kind == "function" then
            graphs[owner.name] = complete.graphs[index]
        end
    end
    -- `lanes()` is called; the arm's closure is not made.
    graphops.hold(graphs, {"invoke", "Closure"}, {guarded = "2 0", plain = "1 0"})
end

-- All-known interpretation of the core form answers what the core runs.
-- The host here has no table.sort, so the core cases alone hold
-- descending to its answer.
function M.interpretationAnswersTheFixture()
    local function run(name, ...)
        return interpret.run(core, name, table.pack(...))
    end

    test.eq(run("upper", "ab1c")[1], "AB1C")
    local text = run("renamed", "one two three", {one = "1", three = "3"})
    test.eq(text[1], "1 two 3")
    test.eq(text[2], 3)
    test.eq(run("digits", "a1b23")[1], 6)
    test.eq(run("stepped", 10, 3)[1], 22)
    test.eq(run("stepped", 10, -1)[1], 0)
    test.eq(run("chained", 5, 48271)[1], 241355)
    test.eq(run("chained", 2147483646, 2)[1], 4294967292)
end

return M
