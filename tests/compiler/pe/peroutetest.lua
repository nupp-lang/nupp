-- The real build's routing: a module piece (`corepiece`) builds each function
-- through the partial evaluator where it supports the function's constructs
-- and through `functiongraph` otherwise, and records which path each took and
-- why, which the build summarizes (`nupp.compiler.pe.route`).
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local corepiece = require("nupp.compiler.vm.corepiece")
local recordfactory = require("helpers.recordfactory")
local tagged = require("nupp.compiler.vm.taggedprofile")
local route = require("nupp.compiler.pe.route")
local M = {}

local NAME = "peroute"
local PATH = "=" .. NAME .. ".nupp"

local SOURCE = [[
module peroute

local record Pair
    left: integer
    right: integer
end

local function twice(a: integer): integer
    return a * 2
end

-- Known arguments to a function with no observable effect: computed.
local function answer(): integer
    return twice(21)
end

-- Exported, so the core form reads it through the export.
export function sum(a: integer, b: integer): integer
    local p = Pair(left = a, right = b)
    return p.left + p.right
end

-- Writes to the host, through a global the evaluator does not build yet; a
-- call of it is never run while the program is built.
local function say(text: string): nil
    print(text)
end

local function greet(): nil
    say("hi")
end

-- A function value the core form does not have yet.
local function adder(a: integer): any
    return function(b: integer): integer
        return a + b
    end
end

local counter: integer = 0

-- Module state, which the core form refuses to read.
local function bump(): integer
    counter = counter + 1
    return counter
end

export const result = answer() + sum(1, 2) + bump()
greet()
adder(1)
]]

local function checked()
    local parsed = parser.parse(SOURCE, PATH)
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

-- The program's one module as the real build makes its piece, and its
-- graphs by function name as the whole program routed the same way has them.
local function built()
    local p = recordfactory.describe({checked()}, NAME)
    local own
    for index, piece in ipairs(corepiece.compile(p, tagged.forVersion(corepiece.VERSION))) do
        if piece.module.name == NAME then
            own = piece
        end
    end
    local whole = recordfactory.describe({checked()}, NAME)
    local complete = program.compile(whole, route.profile(tagged.forVersion(corepiece.VERSION)))
    local graphs = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" then
            graphs[owner.name] = complete.graphs[index]
        end
    end

    return assert(own, "the program's own piece"), graphs
end

local piece, graphs = built()

local function routes()
    local out = {}
    for at, owner in ipairs(piece.owners) do
        out[owner.key] = piece.routes[at]
    end

    return out
end

local function invokes(g)
    local n = 0
    for _, block in ipairs(g.blocks) do
        if block.term.kind == "invoke" then
            n = n + 1
        end
    end

    return n
end

function M.supportedFunctionsAreTheEvaluators()
    local taken = routes()
    for _, key in ipairs({"twice", "answer", "sum", "greet"}) do
        test.eq(taken[key], true, key .. ": " .. tostring(taken[key]))
    end
end

function M.theRestFallBackWithTheirReason()
    local taken = routes()
    test.eq(piece.routes[1], false, "the initializer takes no route")
    assert(type(taken.adder) == "string" and taken.adder:find("unsupported", 1, true), tostring(taken.adder))
    assert(type(taken.bump) == "string" and taken.bump:find("module state", 1, true), tostring(taken.bump))
    assert(type(taken.say) == "string" and taken.say:find("global print", 1, true), tostring(taken.say))
end

function M.onlyCallsWithoutEffectsRunAtBuildTime()
    test.eq(invokes(graphs.answer), 0, "twice(21) is computed")
    assert(invokes(graphs.greet) >= 1, "say(\"hi\") prints when the program runs, not while it is built")
end

function M.theSummaryCountsEachPath()
    local made = route.summary(NAME, {piece})
    test.eq(made.format, route.FORMAT)
    test.eq(made.case, NAME)
    test.eq(made.functions, made.evaluator + made.functiongraph)
    test(made.functiongraph >= 3, "adder, bump and say")
    test(made.evaluator >= 4, "the supported functions")
    local reasons = 0
    for _, entry in ipairs(made.reasons) do
        reasons = reasons + entry.count
        assert(not entry.reason:find(" at %d+:%d+"), "a reason kind leaves out its position")
    end
    test.eq(reasons, made.functiongraph)
    test.eq(#made.modules, 1)
    test.eq(made.modules[1].module, NAME)
    for _, entry in ipairs(made.modules[1].functions) do
        test(entry.path == route.EVALUATOR or entry.path == route.FUNCTIONGRAPH, entry.key)
        test.eq(entry.reason ~= nil, entry.path == route.FUNCTIONGRAPH, entry.key)
    end
end

-- A routed profile is its own, so the build can route a profile it was given
-- already routed.
function M.routingIsIdempotent()
    local base = tagged.forVersion(corepiece.VERSION)
    local once = route.profile(base)
    test(once ~= base)
    test(route.profile(once) == once)
end

return M
