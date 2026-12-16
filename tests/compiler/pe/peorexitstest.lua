-- Or-exits through the partial evaluator: `or return`, a protected call's
-- `or return`, `or break` and `or continue`, in functions that hold no
-- owner and in functions whose owners the exit releases, are built by the
-- evaluator, the routed program verifies whole, and interpretation of the
-- core form answers what the core runs. The core runs the fixture built
-- both ways (tests/core/guests/run.lua, cases peOrExits and
-- peOrExitsLowered) and holds both to one result, which records the order
-- the owners closed in.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local corepiece = require("nupp.compiler.vm.corepiece")
local recordfactory = require("helpers.recordfactory")
local paths = require("helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")
local tagged = require("nupp.compiler.vm.taggedprofile")
local program = require("nupp.compiler.vm.programgraph")
local route = require("nupp.compiler.pe.route")
local M = {}

local FILES = {name = "nupp.core.catalogpecleanupsfiles", path = paths.tests .. "/core/catalog-pe-cleanups-files.nupp"}
local ENTRY = {name = "nupp.core.catalogpeorexits", path = paths.tests .. "/core/catalog-pe-or-exits.nupp"}

-- The fixture's two modules, checked in order, the files first.
local function checked()
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local declared = env.ensureProjectIndex(env).declaredModules
    local out = {}
    for index, source in ipairs({FILES, ENTRY}) do
        local file = assert(io.open(source.path, "rb"))
        local text = file:read("a")
        file:close()
        local parsed = parser.parse(text, source.path)
        test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
        local diagnostics, moduleType = checker.check(parsed, source.path, env, {
            moduleName = source.name,
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
        end
        declared[source.name] = true
        env.loaded[source.name] = {type = moduleType, exports = parsed.moduleExports}
        out[index] = {name = source.name, path = source.path, parsed = parsed, diagnostics = diagnostics}
    end

    return out
end

local inputs = checked()
-- The entry module's piece as the real build makes it, routed.
local piece
for _, made in ipairs(
    corepiece.compile(recordfactory.describe(inputs, ENTRY.name), tagged.forVersion(corepiece.VERSION))
) do
    if made.module.name == ENTRY.name then
        piece = made
    end
end
assert(piece, "the entry module's piece")

local function shown(route)
    return type(route) == "table" and table.concat(route, "; ") or tostring(route)
end

function M.everyFunctionIsTheEvaluators()
    local functions = 0
    for at, owner in ipairs(piece.owners) do
        local route = piece.routes[at]
        if route ~= nil and route ~= false then
            functions = functions + 1
            test.eq(route, true, tostring(owner.key) .. ": " .. shown(route))
        end
    end
    assert(functions >= 10, "the fixture's functions: " .. functions)
end

function M.theRoutedGraphsVerify()
    local routed = program.compile(recordfactory.describe(checked(), ENTRY.name), route.profile(tagged.forVersion(8)))
    for _, g in ipairs(routed.graphs) do
        graph.verify(g)
    end
end

-- All-known interpretation of the core form answers what the core runs.
function M.interpretationAnswersTheFixture()
    local core = coreform.desugar(inputs[2].parsed.root, ENTRY.path)

    local function run(name, ...)
        local results = interpret.run(core, name, table.pack(...))
        return table.unpack(results, 1, results.n)
    end

    test.eq(run("doubled", "21"), 42)
    test.eq(run("doubled", "x"), nil)
    local good, none = run("scaled", {a = 4}, "a")
    test.eq(good, 40)
    test.eq(none, nil)
    local bad, why = run("scaled", {}, "b")
    test.eq(bad, nil)
    test.eq(why, "absent")
    test.eq(run("guarded", 2), 7)
    local failed, problem = run("guarded", -1)
    test.eq(failed, nil)
    test.eq(problem, "negative")
    test.eq(run("summed", {1, nil, 3, 4, 5}, 5, 4), 4)
    test.eq(run("summed", {1, 2}, 2, 9), 3)
end

return M
