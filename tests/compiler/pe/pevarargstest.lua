-- Varargs and multiple results through the partial evaluator: every function
-- of the core guest fixture is variadic, reads `...`, or ends a list in a
-- call whose every result the list takes, and the evaluator builds each one
-- into the tagged guest graph, reading the pack of extra arguments and
-- spreading it as functiongraph does. The core runs the fixture built both
-- ways (tests/core/guests/run.lua, cases peVarargs and peVarargsLowered) and
-- holds both to one result, `select('#', ...)` and trailing nils included.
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

local NAME = "nupp.core.catalogpevarargs"
local PATH = paths.tests .. "/core/catalog-pe-varargs.nupp"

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

-- How many of graph `g`'s operations are `op`, a call counted as `invoke`.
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
    assert(functions >= 16, "the fixture's functions: " .. functions)
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(built, 8))
end

-- The pack is read and copied as functiongraph reads and copies it: each
-- `...` value an index of it, each spread a library call or a call whose
-- last argument it is, and the parameters the same.
function M.thePackIsReadAsFunctiongraphReadsIt()
    local lowered = byName(program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8)))
    local mine = byName(built)
    for _, name in ipairs({
        "count",
        "firstOf",
        "one",
        "pair",
        "all",
        "prefixed",
        "sum",
        "forward",
        "from",
        "named",
        "ones"
    }) do
        test.eq(mine[name].nparams, lowered[name].nparams, name .. " parameters")
        for _, op in ipairs({"GetIdx", "LibCall", "invoke"}) do
            test.eq(count(mine[name], op), count(lowered[name], op), name .. " " .. op)
        end
    end
end

-- A call of a variadic function whose arguments are known is interpreted,
-- so the arguments that fill `digits`' and `only`'s parameters fold.
function M.knownVariadicCallsFold()
    local lowered = byName(program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8)))
    local mine = byName(built)
    assert(count(mine.spread, "invoke") < count(lowered.spread, "invoke"), "spread's calls")
end

-- All-known interpretation of the core form answers what the core runs.
function M.interpretationAnswersTheFixture()
    local function run(name, ...)
        return interpret.run(core, name, table.pack(...))
    end

    test.eq(run("count").n, 1)
    test.eq(run("count")[1], 0)
    test.eq(run("count", nil)[1], 1)
    test.eq(run("count", 1, nil, nil)[1], 3)
    test.eq(run("firstOf")[1], -1)
    test.eq(run("firstOf", 4, 5)[1], 4)
    local one = run("one", 1, 2, 3)
    test.eq(one.n, 1)
    test.eq(one[1], 1)
    local pair = run("pair", 5)
    test.eq(pair.n, 2)
    test.eq(pair[1], 5)
    test.eq(pair[2], nil)
    test.eq(run("all", 1, nil).n, 2)
    test.eq(run("all").n, 0)
    local prefixed = run("prefixed", 3, 4, 5)
    test.eq(prefixed.n, 3)
    test.eq(prefixed[1] * 100 + prefixed[2] * 10 + prefixed[3], 3045)
    test.eq(run("sum", 1, 2, 3)[1], 4006)
    test.eq(run("forward", 1, 2)[1], 303003)
    test.eq(run("from", 2, 1, 2, 3)[1], 2)
    test.eq(run("named", 1, 2, 3)[1], 303)
    test.eq(run("named")[1], 0)
    test.eq(run("adder", 100)[1](5, 6, nil), 135)
    test.eq(run("spread")[1], 15120210)
end

return M
