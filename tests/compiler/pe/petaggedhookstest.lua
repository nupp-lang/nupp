-- The tagged profile's guarded operations and library loops through the
-- partial evaluator: every function of the core guest fixture lowers a
-- construct through the profile's `loop` or `when` (table.sort's and
-- string.gsub's calls, a numeric loop's zero-step refusal, an exact integer
-- chain's fallback), and the evaluator builds each one into the tagged
-- guest graph as functiongraph does. The core runs the fixture built both
-- ways (tests/core/guests/run.lua, cases peTaggedHooks and
-- peTaggedHooksLowered) and holds both to one result.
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
local guest = require("nupp.compiler.pe.guest")
local tagged = require("nupp.compiler.vm.taggedprofile")
local M = {}

local NAME = "nupp.core.catalogpetaggedhooks"
local PATH = paths.tests .. "/core/catalog-pe-tagged-hooks.nupp"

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
local lowered = program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8))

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

-- How many of graph `g`'s operations are `op`, a terminator counted by kind.
local function count(g, op)
    local n = 0
    for _, block in ipairs(g.blocks) do
        for _, name in ipairs(block.op) do
            if name == op then
                n = n + 1
            end
        end
        if block.term and block.term.kind == op then
            n = n + 1
        end
    end

    return n
end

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

function M.everyFunctionOwnerIsBuiltByTheEvaluator()
    local functions = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            functions = functions + 1
            test.eq(evaluated[owner.id], true, owner.name .. ": " .. tostring(evaluated[owner.id]))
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

-- A library loop goes round as functiongraph's does: its step a library
-- call in the header, its body the comparator's or replacement's call.
function M.libraryLoopsGoRoundAsFunctiongraphsDo()
    local mine, theirs = byName(built), byName(lowered)
    for _, name in ipairs({"descending", "upper", "renamed", "digits"}) do
        assert(backEdges(mine[name]) > 0, name .. " goes round")
        test.eq(backEdges(mine[name]), backEdges(theirs[name]), name .. " back edges")
        for _, op in ipairs({"LibCall", "GetIdx", "SetIdx", "invoke"}) do
            test.eq(count(mine[name], op), count(theirs[name], op), name .. " " .. op)
        end
    end
end

-- A guarded operation branches where functiongraph's does: the zero step's
-- refusal and the exact chain's fallback in the closure each run on one
-- arm.
function M.guardedOperationsBranchAsFunctiongraphsDo()
    local mine, theirs = byName(built), byName(lowered)
    for _, name in ipairs({"stepped", "advance"}) do
        assert(count(mine[name], "branch") > 0, name .. " branches")
        for _, op in ipairs({"LibCall", "invoke"}) do
            test.eq(count(mine[name], op), count(theirs[name], op), name .. " " .. op)
        end
    end
end

-- Outside a function that acquires cleanups, a fresh result tracks nothing
-- and no call continues past a failure, as in functiongraph.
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
-- no checked owner, as functiongraph does.
function M.aBindingTheTargetNeverAnswersIsNotBuilt()
    local chunk = require("nupp.compiler.vm.corechunk")
    local route = require("nupp.compiler.pe.route")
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

    local function compiled(profile)
        local catalog = assert(chunk.describeModule(source, "scalar-capability.nupp"))
        local complete = program.compile(catalog, profile)
        local graphs = {}
        for index, owner in ipairs(catalog.owners) do
            if owner.kind == "function" then
                graphs[owner.name] = {graph = complete.graphs[index], owner = owner}
            end
        end

        return graphs
    end

    local chosen = route.profile(tagged.forVersion(8))
    local mine, theirs = compiled(chosen), compiled(tagged.forVersion(8))
    for _, name in ipairs({"guarded", "plain"}) do
        local taken = chosen.routes[mine[name].owner]
        test.eq(taken, true, name .. ": " .. (type(taken) == "table" and table.concat(taken, "; ") or tostring(taken)))
        for _, op in ipairs({"invoke", "NewClosure", "CallMethod"}) do
            test.eq(count(mine[name].graph, op), count(theirs[name].graph, op), name .. " " .. op)
        end
    end
    -- `lanes()` is called; the arm's closure is not made.
    assert(count(mine.guarded.graph, "invoke") >= 1, "the capability call evaluates its argument")
    test.eq(count(mine.guarded.graph, "NewClosure"), 0)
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
