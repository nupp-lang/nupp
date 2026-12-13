-- `own.partition` through the partial evaluator: the call's type does not
-- say it gives two values, so a `local` that binds two names from it asks
-- the profile for both parts, as `functiongraph` does. The program is built
-- by the evaluator and run on the core. An assignment of the parts to names
-- never reaches the evaluator: the checker refuses it, since the parts are
-- borrowed from the parent.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local artifact = require("nupp.compiler.vm.coreartifact")
local recordfactory = require("helpers.recordfactory")
local graph = require("nupp.compiler.vm.graph")
local coreform = require("nupp.compiler.pe.coreform")
local evaluate = require("nupp.compiler.pe.evaluate")
local M = {}

local NAME = "pepartition"
local PATH = "=" .. NAME .. ".nupp"

local SOURCE = [[
module pepartition

local record Buffer
    count: integer
end

local record Part
    first: integer
    count: integer
end

-- Both parts bound by one `local`.
local function bound(exclusive buffer: Buffer, mid: integer): integer
    @unsafe do
        local left, right = own.partition(
            buffer,
            Part(first = 1, count = mid),
            Part(first = mid + 1, count = buffer.count - mid)
        )
        return left.first * 1000 + left.count * 100 + right.first * 10 + right.count
    end
end

-- The parts of a part, bound in a scope inside the first's.
local function nested(exclusive buffer: Buffer, mid: integer): integer
    @unsafe do
        local left, right = own.partition(
            buffer,
            Part(first = 1, count = mid),
            Part(first = mid + 1, count = buffer.count - mid)
        )
        do
            local inner, outer = own.partition(
                right,
                Part(first = right.first, count = 1),
                Part(first = right.first + 1, count = right.count - 1)
            )
            return left.count * 1000 + inner.first * 100 + outer.first * 10 + outer.count
        end
    end
end

local a = Buffer(count = 5)
local b = Buffer(count = 7)
export const fromLocal = bound(a, 2)
export const fromNested = nested(b, 3)
]]

local function check(source)
    local parsed = parser.parse(source, PATH)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, PATH, env, {
        moduleName = NAME,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })

    return parsed, diagnostics
end

local parsed, diagnostics = check(SOURCE)
for _, diagnostic in ipairs(diagnostics) do
    assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
end
local described = recordfactory.describe({{name = NAME, path = PATH, parsed = parsed, diagnostics = diagnostics}}, NAME)
local core = coreform.desugar(parsed.root, PATH, {})
local evaluated = {}
local built = program.compile(described, evaluate.programProfile(core, {module = NAME, path = PATH}, evaluated))

function M.theEvaluatorBuildsEveryFunction()
    local seen = 0
    for _, owner in ipairs(built.catalog.owners) do
        if owner.scope.name == NAME then
            test.eq(evaluated[owner.id], true, tostring(owner.name) .. ": " .. tostring(evaluated[owner.id]))
            seen = seen + 1
        end
    end
    test.eq(seen, 3)
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
end

function M.aLocalTakesBothParts()
    local bytes = artifact.chunk(executable.fromChecked(built, 8))
    local exports, problem = load(bytes, "@" .. PATH, "b")
    test.eq(problem, nil)
    -- left 1..2, right 3..5
    test.eq(exports.fromLocal, 1233)
    -- left 1..3, right 4..7, whose parts are 4..4 and 5..7
    test.eq(exports.fromNested, 3453)
end

function M.theCheckerRefusesAnAssignmentOfTheParts()
    local _, found = check(
        [[
module pepartition

local record Part
    count: integer
end

local function assigned(exclusive whole: Part): integer
    @unsafe do
        local left, right = own.partition(whole, Part(count = 0), Part(count = 0))
        left, right = own.partition(whole, Part(count = 1), Part(count = 2))
        return left.count + right.count
    end
end
]]
    )
    local refused = false
    for _, diagnostic in ipairs(found) do
        refused = refused or diagnostic.code == "NUPP2608" and diagnostic.line == 10
    end
    test.eq(refused, true, "an assignment of partition's parts checks")
end

return M
