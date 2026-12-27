-- Or-exits through the partial evaluator: `or return`, a protected call's
-- `or return`, `or break` and `or continue`, in functions that hold no
-- owner and in functions whose owners the exit releases, are built by the
-- evaluator, and the program verifies whole. The core runs the fixture
-- (tests/core/guests/run.nupp, case peOrExits), whose result records the order the owners closed in.
local places = require("tests.helpers.places")
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local recordfactory = require("tests.helpers.recordfactory")
local paths = require("tests.helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local route = require("nupp.compiler.pe.route")
local program = require("nupp.compiler.vm.programgraph")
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
        test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
        local diagnostics, moduleType = checker.check(parsed, source.path, env, {
            moduleName = source.name,
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", places.line(diagnostic, parsed.source) .. ": " .. diagnostic.message)
        end
        declared[source.name] = true
        env.loaded[source.name] = {type = moduleType, exports = parsed.moduleExports}
        out[index] = {name = source.name, path = source.path, parsed = parsed, diagnostics = diagnostics}
    end

    return out
end

local inputs = checked()
local built = program.compile(recordfactory.describe(inputs, ENTRY.name), route.profile())

function M.everyFunctionIsBuiltAndVerifies()
    local functions = 0
    for index, owner in ipairs(built.catalog.owners) do
        graph.verify(built.graphs[index])
        if owner.kind == "function" and owner.scope.name == ENTRY.name then
            functions = functions + 1
        end
    end
    assert(functions >= 10, "the fixture's functions: " .. functions)
end

return M
