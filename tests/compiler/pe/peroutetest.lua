-- The real build's routing: a module piece (`corepiece`) builds each function
-- through the partial evaluator where it supports the function's constructs
-- and through `functiongraph` otherwise, and records which path each took and
-- why, which the build summarizes (`nupp.compiler.pe.route`).
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local coreform = require("nupp.compiler.pe.coreform")
local corechunk = require("nupp.compiler.vm.corechunk")
local corepiece = require("nupp.compiler.vm.corepiece")
local recordfactory = require("helpers.recordfactory")
local tagged = require("nupp.compiler.vm.taggedprofile")
local route = require("nupp.compiler.pe.route")
local contracts = require("nupp.compiler.vm.coregraphcontracts")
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

-- A function the core form is made to refuse (`refusing`): `functiongraph`
-- builds it, and each refusal is reported.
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

-- `make`, with the core form refusing the body of function `widen` for two
-- reasons: no construct is left that it refuses and `functiongraph` builds.
local function refusing(make)
    local desugar = coreform.desugar
    coreform.desugar = function(root, filename, refused, sites)
        local core = desugar(root, filename, refused, sites)
        local widen = core.byName.widen
        if refused ~= nil and widen ~= nil then
            refused[
                widen.node
            ] = {"core form: unsupported first construct at 60:5", "core form: unsupported second construct at 63:5"}
        end

        return core
    end
    local results = table.pack(pcall(make))
    coreform.desugar = desugar
    assert(results[1], results[2])

    return table.unpack(results, 2, results.n)
end

local piece, graphs, wholeRoutes = refusing(built)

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
    assert(all:find("unsupported first construct", 1, true), all)
    assert(all:find("unsupported second construct", 1, true), all)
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

-- A watched chunk's functions are replaced as it runs, so a loop already
-- running calls the new one: no function holds what another computed.
function M.aReplaceableFunctionIsCalledNotComputed()
    local p = recordfactory.describe({checked()}, NAME)
    local profile = route.profile(tagged.forVersion(corepiece.VERSION), true)
    local seen = 0
    for _, owner in ipairs(p.owners) do
        if owner.kind == "function" and owner.name == "answer" then
            seen = seen + 1
            test.eq(invokes(program.ownerGraph(p, owner, profile)), 1, "twice(21) is called")
            test.eq(route.taken(profile, owner), true)
        end
    end
    test.eq(seen, 1)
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

-- A program of two modules whose entry requires the other three times: twice
-- as it starts and once in a function.
local LIBRARY = [[
module peroutelib

export function one(): integer
    return 1
end
]]

local USER = [[
module perouteuser

local lib = require("peroutelib")
local other = require("peroutelib")

export function late(): integer
    local again = require("peroutelib")
    return again.one() + lib.one()
end

export const total = lib.one() + other.one()
]]

local function checkedSource(source, name, env)
    local path = "=" .. name .. ".nupp"
    local parsed = parser.parse(source, path)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    env = env or environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics, moduleType = checker.check(parsed, path, env, {
        moduleName = name,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
    end

    return {name = name, path = path, parsed = parsed, diagnostics = diagnostics, type = moduleType}
end

-- The catalog of that program, a profile routing it, and the entry's
-- initializer and its function `late`, each with the evaluator's graph of
-- it, which passed the gates, and its checked require sites.
local function requiring()
    local library = checkedSource(LIBRARY, "peroutelib")
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    env.loaded.peroutelib = {type = library.type, exports = library.parsed.moduleExports}
    local p = recordfactory.describe({checkedSource(USER, "perouteuser", env), library}, "perouteuser")
    local profile = route.profile(tagged.forVersion(corepiece.VERSION))
    local sites = contracts.admit(p, corepiece.VERSION, #p.modules).sitesByOwner
    local found = {}
    for _, owner in ipairs(p.owners) do
        if owner.scope.name == "perouteuser" and (owner.kind == "module" or owner.name == "late") then
            local g = profile.ownerGraph(p, owner)
            local taken = route.taken(profile, owner)
            test.eq(taken, true, type(taken) == "table" and table.concat(taken, "; ") or tostring(taken))
            found[owner.kind] = {owner = owner, graph = g, sites = sites[owner.id] or {}}
        end
    end

    return p, assert(found.module, "the initializer"), assert(found["function"], "late")
end

-- A function's graph holds a Require for each of its checked sites, in
-- order, of the site's module at the site's place.
function M.aFunctionsRequiresAreItsCheckedSites()
    local p, _, late = requiring()
    local site = late.sites[1]
    test.eq(#late.sites, 1)
    test.eq(route.refusal(p, late.owner, late.graph, late.sites), nil)
    test.eq(route.refusal(p, late.owner, late.graph, nil), nil, "a catalog refused admission names no sites")
    test.eq(
        route.refusal(p, late.owner, late.graph, {}),
        "evaluate: graph refused: a require differs from its checked site",
        "a Require no site names"
    )
    test.eq(
        route.refusal(p, late.owner, late.graph, {
            {module = "peroutelib.other", node = site.node}
        }),
        "evaluate: graph refused: a require differs from its checked site",
        "a Require of another module"
    )
    test.eq(
        route.refusal(p, late.owner, late.graph, {
            {module = site.module, node = late.owner.body}
        }),
        "evaluate: graph refused: a require differs from its checked site",
        "a Require at another place"
    )
    test.eq(
        route.refusal(p, late.owner, late.graph, {
            site,
            site
        }),
        "evaluate: graph refused: 1 checked require sites have no Require",
        "a site with no Require"
    )
end

-- A library function called through its value, as a program that carries the
-- library's values calls one the core does not make itself, is loaded before
-- the arguments are evaluated, which may load another.
function M.aLibraryValueIsLoadedBeforeTheArgumentsOfItsCall()
    local name = "nupp.runtime.libraryvalues"
    local catalog, problem = corechunk.describeModule(
        "module "
        .. name
        .. "\nexport const functions: {[string]: any} = {\n"
        .. "    refuse = function(value: any): any\n"
        .. "        error(string.format(\"got %s\", type(value)), 2)\n    end\n}\n",
        "libraryvalues.nupp",
        "@libraryvalues.nupp",
        "libraryvalues"
    )
    assert(catalog, problem)
    local profile = route.profile(tagged.forVersion(corepiece.VERSION))
    local functions = 0
    for _, owner in ipairs(catalog.owners) do
        if owner.kind == "function" then
            program.ownerGraph(catalog, owner, profile)
            test.eq(route.taken(profile, owner), true, tostring(owner.name))
            functions = functions + 1
        end
    end
    assert(functions >= 1, "the module's function is routed")
end

-- An initializer's graph loads each checked site's module at the site's
-- place, among the loads no site names and in any order.
function M.anInitializersRequiresCoverItsCheckedSites()
    local p, initializer = requiring()
    local sites = initializer.sites
    test.eq(#sites, 2)
    test.eq(route.refusal(p, initializer.owner, initializer.graph, sites), nil)
    test.eq(route.refusal(p, initializer.owner, initializer.graph, {sites[2], sites[1]}), nil, "in any order")
    test.eq(route.refusal(p, initializer.owner, initializer.graph, {}), nil, "loads no site names")
    test.eq(
        route.refusal(p, initializer.owner, initializer.graph, {
            sites[1],
            sites[2],
            sites[1]
        }),
        "evaluate: graph refused: 1 checked require sites have no Require",
        "one load answers one site"
    )
    test.eq(
        route.refusal(p, initializer.owner, initializer.graph, {
            {module = "peroutelib.other", node = sites[1].node},
            {module = sites[2].module, node = p.owners[1].body}
        }),
        "evaluate: graph refused: 2 checked require sites have no Require",
        "another module, and another place"
    )
end

-- A graph that is not the owner's fails the owner's own checks.
function M.aGraphOfAnotherOwnerIsRefused()
    local p, initializer, late = requiring()
    local problem = route.refusal(p, initializer.owner, late.graph, initializer.sites)
    assert(problem and problem:find("^evaluate: graph refused: "), tostring(problem))
end

-- A graph of more blocks than a core graph carries is refused, and one of
-- exactly that many is not.
function M.aGraphOfMoreBlocksThanACoreGraphCarriesIsRefused()
    local schema = require("nupp.compiler.vm.coregraphschema")
    local real = schema.limits
    local p, _, late = requiring()
    local blocks = #late.graph.blocks
    assert(blocks > 1, "late has one block")

    local function refusedAt(limit)
        schema.limits = function()
            local limits = real()
            limits.blocks = limit
            return limits
        end
        local ok, problem = pcall(route.refusal, p, late.owner, late.graph, late.sites)
        schema.limits = real
        assert(ok, tostring(problem))

        return problem
    end

    test.eq(refusedAt(blocks), nil, "as many as it may carry")
    test.eq(
        refusedAt(blocks - 1),
        "evaluate: graph refused: " .. blocks .. " blocks (at most " .. (blocks - 1) .. ")",
        "one more"
    )
end

-- An owner whose evaluator graph a gate refuses is `functiongraph`'s after
-- all, and the profile records the refusal as the reason.
function M.aRefusedGraphFallsBackToFunctiongraph()
    local evaluate = require("nupp.compiler.pe.evaluate")
    local real = evaluate.ownerGraph
    local p = requiring()
    local plain = program.compile(requiring(), tagged.forVersion(corepiece.VERSION))
    local profile = route.profile(tagged.forVersion(corepiece.VERSION))
    -- The evaluator's graph of `late` without its Require.
    evaluate.ownerGraph = function(core, catalog, owner, options)
        local g = real(core, catalog, owner, options)
        if owner.name == "late" then
            for _, block in ipairs(g.blocks) do
                for at, op in ipairs(block.op) do
                    if op == "Require" then
                        block.op[at] = "Nil"
                        block.args[at] = {}
                    end
                end
            end
        end

        return g
    end
    local ok, complete = pcall(program.compile, p, profile)
    evaluate.ownerGraph = real
    assert(ok, tostring(complete))
    local checkedOwners = 0
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.scope.name == "perouteuser" and (owner.kind == "module" or owner.kind == "function") then
            local taken = route.taken(profile, owner)
            if owner.name == "late" then
                test.eq(type(taken), "table")
                test.eq(taken[1], "evaluate: graph refused: 1 checked require sites have no Require")
                -- The graph the program holds is `functiongraph`'s.
                local requires = 0
                for _, block in ipairs(complete.graphs[index].blocks) do
                    for _, op in ipairs(block.op) do
                        requires = requires + (op == "Require" and 1 or 0)
                    end
                end
                test.eq(requires, 1)
                test.eq(#complete.graphs[index].blocks, #plain.graphs[index].blocks)
            else
                test.eq(taken, true)
            end
            checkedOwners = checkedOwners + 1
        end
    end
    test.eq(checkedOwners, 2)
end

-- A module whose initializer acquires cleanups.
local function cleanupModule()
    local corechunk = require("nupp.compiler.vm.corechunk")
    local display = "peroutecleanup.nupp"
    local p, problem = corechunk.describeModule(
        [[
local array = table.Array
const storage = array.scalar(array.number, 2)
const values = storage:write()
values[1] = 3
local first = values[1]
own.drop(values)
return first
]],
        display,
        "@" .. display,
        "peroutecleanup"
    )
    assert(p, problem)

    return p
end

-- The Destroys graph `g` holds.
local function destroys(g)
    local n = 0
    for _, block in ipairs(g.blocks) do
        for _, op in ipairs(block.op) do
            n = n + (op == "Destroy" and 1 or 0)
        end
    end

    return n
end

-- An initializer that acquires cleanups is routed as any other is, by the
-- routed profile itself rather than a cleanup variant of it: the profile
-- records the path it took.
function M.anInitializerThatAcquiresCleanupsIsRouted()
    local profile = route.profile(tagged.forVersion(corepiece.VERSION))
    local complete = program.compile(cleanupModule(), profile)
    local seen = 0
    for _, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "module" and owner.scope.name == "peroutecleanup" then
            test(complete.catalog.cleanupOwners[owner.id], "the initializer acquires cleanups")
            test(profile.forOwner(complete.catalog, owner) == profile, "no cleanup variant")
            local taken = route.taken(profile, owner)
            test.eq(taken, true, type(taken) == "table" and table.concat(taken, "; ") or tostring(taken))
            seen = seen + 1
        end
    end
    test.eq(seen, 1)
end

-- An initializer that acquires cleanups and that the evaluator refuses is
-- lowered by `functiongraph` with the cleanup variant, as it is unrouted.
function M.aRefusedInitializerThatAcquiresCleanupsReleasesAsFunctiongraph()
    local evaluate = require("nupp.compiler.pe.evaluate")
    local real = evaluate.ownerGraph
    local plain = program.compile(cleanupModule(), tagged.forVersion(corepiece.VERSION))
    local profile = route.profile(tagged.forVersion(corepiece.VERSION))
    evaluate.ownerGraph = function(core, catalog, owner, options)
        if owner.kind == "module" then
            error("evaluate: refused for the test", 0)
        end

        return real(core, catalog, owner, options)
    end
    local ok, complete = pcall(program.compile, cleanupModule(), profile)
    evaluate.ownerGraph = real
    assert(ok, tostring(complete))
    local seen = 0
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "module" and owner.scope.name == "peroutecleanup" then
            test.eq(route.taken(profile, owner)[1], "evaluate: refused for the test")
            local g = complete.graphs[index]
            assert(destroys(g) > 0, "the initializer releases its owner")
            test.eq(destroys(g), destroys(plain.graphs[index]))
            test.eq(#g.blocks, #plain.graphs[index].blocks)
            seen = seen + 1
        end
    end
    test.eq(seen, 1)
end

-- A numeric loop of known controls runs as the program is built only when
-- it is brief. Its length is not the wrapped integer distance between its
-- controls: a loop over nearly every integer stays a loop.
function M.aLoopOverTheIntegersIsNotRunAtBuildTime()
    local input = checkedSource(
        [[
module perouteloops

export function brief(): integer
    local n: integer = 0
    for i = 1, 3 do
        n = n + 1
    end
    return n
end

export function whole(): integer
    local n: integer = 0
    for i = -9223372036854775807, 9223372036854775807 do
        n = n + 1
        if n >= 3 then
            break
        end
    end
    return n
end

export function down(): integer
    local n: integer = 0
    for i = 9223372036854775807, -9223372036854775807, -1 do
        n = n + 1
        if n >= 3 then
            break
        end
    end
    return n
end
]],
        "perouteloops"
    )
    local profile = route.profile(tagged.forVersion(corepiece.VERSION))
    local complete = program.compile(recordfactory.describe({input}, "perouteloops"), profile)
    local blocks = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == "perouteloops" then
            test.eq(route.taken(profile, owner), true, owner.name)
            blocks[owner.name] = #complete.graphs[index].blocks
        end
    end
    test.eq(blocks.brief, 1, "three iterations are computed")
    assert(blocks.whole > 1, "a loop over the integers is one when the program runs")
    assert(blocks.down > 1, "and so is one counting down over them")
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
