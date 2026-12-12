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

-- Writes to the host through a global: a call of it is never run while the
-- program is built.
local function say(text: string): nil
    print(text)
end

local function greet(): nil
    say("hi")
end

-- A closure, and the function it makes, which captures `a`.
local function adder(a: integer): function(integer): integer
    return function(b: integer): integer
        return a + b
    end
end

local counter: integer = 0

-- Module state, read and written through the module's binding.
local function bump(): integer
    counter = counter + 1
    return counter
end

-- An unsigned numeric loop and a goto to a label ending no loop, constructs the core
-- form lacks, each reported.
local function widen(value: any): integer
    local n: integer = 0
    for i = 1ULL, 2ULL do
        n += 1
    end
    goto done
    ::done::
    return n
end

-- A do expression, whose yield gives the local its value.
local function chosen(flag: boolean): integer
    local picked: integer = do
        if flag then
            yield 1
        end
        yield 2
    end

    return picked
end

-- What the initializer holds besides: a record nested in another, a field
-- declared constant and a do expression with a local of its own.
local record Shelf
    count: integer

    record Label
        text: string
    end
end

local limits = {}
const limits.HIGH = 9

local settled: integer = do
    local low = chosen(true)
    if low > 1 then
        yield low
    end
    yield limits.HIGH
end

export const result = answer() + sum(1, 2) + bump() + widen(1)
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
    local profile = route.profile(tagged.forVersion(corepiece.VERSION))
    local complete = program.compile(whole, profile)
    local graphs = {}
    -- The path each of the module's owners took in the whole program, its
    -- initializer first and then its functions as its piece orders them.
    local taken = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" then
            graphs[owner.name] = complete.graphs[index]
        end
        if owner.scope.name == NAME and (owner.kind == "function" or owner.kind == "module") then
            taken[#taken + 1] = route.taken(profile, owner)
        end
    end

    return assert(own, "the program's own piece"), graphs, taken
end

local piece, graphs, wholeRoutes = built()

local function routes()
    local out = {}
    for at, owner in ipairs(piece.owners) do
        out[owner.key] = piece.routes[at]
    end

    return out
end

local function invokes(g)
    local n: integer = 0
    for _, block in ipairs(g.blocks) do
        if block.term.kind == "invoke" then
            n = n + 1
        end
    end

    return n
end

function M.supportedFunctionsAreTheEvaluators()
    local taken = routes()
    for _, key in ipairs({"twice", "answer", "sum", "say", "greet", "adder", "adder/<function>", "bump", "chosen"}) do
        local route = taken[key]
        test.eq(route, true, key .. ": " .. (type(route) == "table" and table.concat(route, "; ") or tostring(route)))
    end
end

-- The module initializer, which declares a record and one nested in another,
-- exports a function and a constant, keeps module state, declares a constant
-- field and binds a do expression's value, is the evaluator's too.
function M.theInitializerIsTheEvaluators()
    local first = piece.routes[1]
    test.eq(first, true, type(first) == "table" and table.concat(first, "; ") or tostring(first))
    local made = route.summary(NAME, {piece})
    test.eq(made.initializers, 1)
    test.eq(made.initializersEvaluator, 1)
    test.eq(made.initializersFunctiongraph, 0)
end

function M.theRestFallBackWithTheirReason()
    local taken = routes()

    -- Every refusal of the core form is recorded, not only the first.
    local reasons = taken.widen
    test.eq(type(reasons), "table")
    local all = table.concat(reasons, "; ")
    assert(#reasons >= 2, all)
    assert(all:find("goto other than to the end of its loop", 1, true), all)
    assert(all:find("unsigned numeric for", 1, true), all)
end

-- The routed profile holds each graph to the build's gates itself, so the
-- program compiled whole chooses each owner's lowering as its piece does,
-- for the same reasons.
function M.theWholeProgramRoutesAsItsPieceDoes()
    local function shown(taken)
        return type(taken) == "table" and table.concat(taken, "; ") or tostring(taken)
    end

    test.eq(#wholeRoutes, #piece.routes)
    for at, taken in ipairs(piece.routes) do
        test.eq(shown(wholeRoutes[at]), shown(taken), piece.owners[at].key)
    end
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
    test.eq(made.functiongraph, 1, "widen")
    test(made.evaluator >= 8, "the supported functions")
    local reasons, sole = 0, 0
    for _, entry in ipairs(made.reasons) do
        reasons = reasons + entry.count
        sole = sole + entry.sole
        assert(not entry.reason:find(" at %d+:%d+"), "a reason kind leaves out its position")
    end
    assert(reasons >= 2, "each kind that refused widen")
    test.eq(sole, 0, "no kind refused widen alone")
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
