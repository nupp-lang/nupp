-- The profile a program is lowered through (`nupp.compiler.pe.route`): the
-- partial evaluator builds every function and module initializer, each graph
-- passes the gates before it is answered, and an owner the evaluator does not
-- build is a compile error that names it, says why and says where.
local places = require("tests.helpers.places")
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local corechunk = require("nupp.compiler.vm.corechunk")
local corepiece = require("nupp.compiler.vm.corepiece")
local recordfactory = require("tests.helpers.recordfactory")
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

-- An unsigned loop and a goto out of no loop.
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
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, PATH, env, {
        moduleName = NAME,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", places.line(diagnostic, parsed.source) .. ": " .. diagnostic.message)
    end

    return {name = NAME, path = PATH, parsed = parsed, diagnostics = diagnostics}
end

-- The program's one module as the build makes its piece, and its graphs by
-- function name as the program compiled whole has them.
local function built()
    local own
    for _, made in ipairs(corepiece.compile(recordfactory.describe({checked()}, NAME))) do
        if made.module.name == NAME then
            own = made
        end
    end
    local complete = program.compile(recordfactory.describe({checked()}, NAME), route.profile())
    local graphs = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" then
            graphs[owner.name] = complete.graphs[index]
        end
    end

    return assert(own, "the program's own piece"), graphs
end

local piece, graphs = built()

local function invokes(g)
    local n: integer = 0
    for _, block in ipairs(g.blocks) do
        if block.term.kind == "invoke" then
            n = n + 1
        end
    end

    return n
end

-- The piece holds the module's initializer and each of its functions.
function M.thePieceHoldsEveryOwner()
    local held = {}
    for _, owner in ipairs(piece.owners) do
        held[owner.key] = true
    end
    for _, key in ipairs({
        "twice",
        "answer",
        "sum",
        "say",
        "greet",
        "adder",
        "adder/<function>",
        "bump",
        "widen",
        "chosen"
    }) do
        assert(held[key], key .. " is not in the piece")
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
    local profile = route.profile({replaceable = true})
    local seen = 0
    for _, owner in ipairs(p.owners) do
        if owner.kind == "function" and owner.name == "answer" then
            seen = seen + 1
            test.eq(invokes(program.ownerGraph(p, owner, profile)), 1, "twice(21) is called")
        end
    end
    test.eq(seen, 1)
end

-- What compiling module `name` of `source` raises.
local function refused(source, name)
    local corechunk = require("nupp.compiler.vm.corechunk")
    local p, problem = corechunk.describeModule(source, name .. ".nupp", "@" .. name .. ".nupp", name)
    assert(p, problem)
    local ok, raised = pcall(program.compile, p, route.profile())
    assert(not ok, name .. " compiled")

    return raised
end

-- A function the evaluator does not support is a compile error that names the
-- function, the construct and its place; nothing else builds it.
function M.anUnsupportedConstructIsACompileErrorAtItsPlace()
    test.eq(
        refused("local function f(): any\n    return ...\nend\nreturn f", "peroutevararg"),
        "cannot compile function `f`: unsupported `...` outside a variadic function at peroutevararg.nupp:2:5"
    )
    test.eq(
        refused("local held = function(): any\n    return ...\nend\nreturn held", "peroutenameless"),
        "cannot compile a function: unsupported `...` outside a variadic function at peroutenameless.nupp:2:5"
    )
end

-- A construct the checker takes and a lowering rule does not is refused at the
-- node the rule lowers, as not supported: the program is at no fault the
-- compiler knows, and nor is the compiler.
function M.aConstructARuleDoesNotLowerIsNotAFaultOfTheCompiler()
    test.eq(
        refused(
            [[
cdef struct perouteBuffer
    size: uint64
end
cdef function peroute_free(takes buffer: perouteBuffer*)
cdef function peroute_create(size: uint64): affine(perouteBuffer*, peroute_free)

local buffer = peroute_create(4096)
print(buffer.size)
]],
            "perouteowned"
        ),
        "cannot compile the top level of module `perouteowned`: "
        .. "unsupported foreign call that passes or returns an owner at perouteowned.nupp:7:16"
    )
    test.eq(
        refused(
            "local count = 0\n@effects(external = true)\ncdef function peroute_probe(): int32\nreturn count",
            "perouteeffects"
        ),
        "cannot compile the top level of module `perouteeffects`: "
        .. "unsupported annotation @effects of this statement at perouteeffects.nupp:2:1"
    )
    test.eq(
        refused(
            "local function g(a: any, b: any): any\n    return a\nend\nlocal function f(...: any): any\n    return g(..., 1)\nend\nreturn f",
            "perouteamong"
        ),
        "cannot compile function `f`: unsupported: `...` among other arguments of a call at perouteamong.nupp:5:12"
    )
    -- What an optional call is given is made only where its callee is present.
    test.eq(
        refused(
            [[
local record R
    id: integer
end
local function close(takes r: R): nil
end
local function open(): affine(R, close)
    return R(id = 1)
end
local function use(borrows r: R): integer
    return r.id
end
local t: any = {f = print}
t.f?.(use(open()))
]],
            "perouteoptional"
        ),
        "cannot compile the top level of module `perouteoptional`: unsupported function that acquires cleanups: "
        .. "owning temporary in a condition at perouteoptional.nupp:13:11"
    )
end

-- The message for each way an owner is refused: by the core form or the
-- evaluator, which give a place, by a lowering rule that gives the chunk with
-- it, and by one that gives none, whose place is the function's own. What is
-- no refusal is a fault of the compiler, and the message says so.
function M.aRefusalNamesTheOwnerTheReasonAndThePlace()
    local owner = {
        kind = "function",
        name = "f",
        scope = {name = "app", path = "src/app.nupp"},
        node = parser.parse("\n\n\nlocal function f() end", "src/app.nupp").root.blocks[1].stats[1]
    }
    for _, case in ipairs({
        {
            "core form: unsupported goto past an owner's declaration at 10:3",
            "cannot compile function `f`: unsupported goto past an owner's declaration at src/app.nupp:10:3"
        },
        {
            "evaluate: unsupported pointer used as a truth value at 10:3 in f",
            "cannot compile function `f`: unsupported pointer used as a truth value at src/app.nupp:10:3"
        },
        {
            "tagged graph: numeric for limit must be a number at src/app.nupp:10:3 [pe/evaluate.nupp:1]",
            "cannot compile function `f`: numeric for limit must be a number at src/app.nupp:10:3"
        },
        {
            "evaluate: unsupported function of 9 blocks (at most 8); split it into smaller functions",
            "cannot compile function `f`: unsupported function of 9 blocks (at most 8); split it into smaller functions "
            .. "at src/app.nupp:4:1"
        },
        {
            "src/nupp/compiler/pe/evaluate.nupp:12: attempt to index a nil value [pe/evaluate.nupp:12]",
            "the compiler failed to build function `f`, a fault of the compiler and not of the program: "
            .. "src/nupp/compiler/pe/evaluate.nupp:12: attempt to index a nil value [pe/evaluate.nupp:12] "
            .. "at src/app.nupp:4:1"
        }
    }) do
        test.eq(route.failure(owner, case[1]), case[2])
    end
    owner.kind = "module"
    test.eq(
        route.failure(owner, "core form: unsupported thing at 2:1"),
        "cannot compile the top level of module `app`: unsupported thing at src/app.nupp:2:1"
    )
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
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    env = env or environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics, moduleType = checker.check(parsed, path, env, {
        moduleName = name,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", places.line(diagnostic, parsed.source) .. ": " .. diagnostic.message)
    end

    return {name = name, path = path, parsed = parsed, diagnostics = diagnostics, type = moduleType}
end

-- The catalog of that program, and the entry's
-- initializer and its function `late`, each with the evaluator's graph of
-- it, which passed the gates, and its checked require sites.
local function requiring()
    local library = checkedSource(LIBRARY, "peroutelib")
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    env.loaded.peroutelib = {type = library.type, exports = library.parsed.moduleExports}
    local p = recordfactory.describe({checkedSource(USER, "perouteuser", env), library}, "perouteuser")
    local profile = route.profile()
    local sites = contracts.admit(p, corepiece.VERSION, #p.modules).sitesByOwner
    local found = {}
    for _, owner in ipairs(p.owners) do
        if owner.scope.name == "perouteuser" and (owner.kind == "module" or owner.name == "late") then
            local g = profile.ownerGraph(p, owner)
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
    local profile = route.profile()
    local functions = 0
    for _, owner in ipairs(catalog.owners) do
        if owner.kind == "function" then
            program.ownerGraph(catalog, owner, profile)
            functions = functions + 1
        end
    end
    assert(functions >= 1, "the module has no function")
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
        "evaluate: unsupported function of " .. blocks .. " blocks (at most " .. (
            blocks - 1
        ) .. "); split it into smaller functions",
        "one more"
    )
end

-- A graph of the evaluator's a gate refuses is not answered: compiling the
-- program fails, as a fault of the compiler that names the owner.
function M.aGraphAGateRefusesFailsTheCompile()
    local evaluate = require("nupp.compiler.pe.evaluate")
    local real = evaluate.ownerGraph
    local p = requiring()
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
    local ok, problem = pcall(program.compile, p, route.profile())
    evaluate.ownerGraph = real
    test.eq(ok, false)
    assert(
        tostring(problem)
            :find(
                "^the compiler failed to build function `late`, a fault of the compiler and not of the program: "
                .. "graph refused: 1 checked require sites have no Require at =perouteuser.nupp:%d+:%d+$"
            ),
        problem
    )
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

-- An initializer that acquires cleanups releases its owner: on the failure
-- edge of each call made while it holds it, and at the `drop`.
function M.anInitializerThatAcquiresCleanupsReleasesThem()
    local complete = program.compile(cleanupModule(), route.profile())
    local seen = 0
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "module" and owner.scope.name == "peroutecleanup" then
            test(complete.catalog.cleanupOwners[owner.id], "the initializer acquires cleanups")
            assert(destroys(complete.graphs[index]) > 0, "the initializer releases its owner")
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
    local profile = route.profile()
    local complete = program.compile(recordfactory.describe({input}, "perouteloops"), profile)
    local blocks = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == "perouteloops" then
            blocks[owner.name] = #complete.graphs[index].blocks
        end
    end
    test.eq(blocks.brief, 1, "three iterations are computed")
    assert(blocks.whole > 1, "a loop over the integers is one when the program runs")
    assert(blocks.down > 1, "and so is one counting down over them")
end

return M
