-- Owners released by the partial evaluator: a function whose locals bind
-- affine values, or whose statements make owning temporaries, is built by
-- the evaluator with the tagged profile's cleanup variant, which releases
-- each owner as the function returns, ends or fails, as its scope ends or a
-- break or continue leaves it, and each temporary as its statement ends.
-- Every other cleanup construct is refused by name, and
-- `functiongraph` builds that function. The core runs a fixture built both
-- ways (tests/core/guests/run.lua, cases peCleanups and peCleanupsLowered)
-- and holds both to one result, which records the order the owners closed in.
-- The owner `assert` answers is the fixture's alone (`asserted`), since the
-- program here has no library to bind `assert` to.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local corepiece = require("nupp.compiler.vm.corepiece")
local recordfactory = require("helpers.recordfactory")
local graph = require("nupp.compiler.vm.graph")
local contracts = require("nupp.compiler.vm.coregraphcontracts")
local semantic = require("nupp.compiler.vm.coregraphverify")
local tagged = require("nupp.compiler.vm.taggedprofile")
local cleanups = require("nupp.compiler.pe.cleanups")
local route = require("nupp.compiler.pe.route")
local M = {}

local NAME = "pecleanups"
local PATH = "=" .. NAME .. ".nupp"

local SOURCE = [[
module pecleanups

local closed: integer = 0

local record File is own.Closeable
    id: integer

    function close(takes self): nil
        local state = @unsafe own.release(self)
        closed = closed * 10 + state.id
    end
end

local function open(id: integer): File
    return File(id = id)
end

-- A returned owner, which a later slice releases.
local function reopen(id: integer): File
    return open(id)
end

local function idOf(borrows f: File): integer
    return f.id
end

local function check(id: integer): integer
    if id > 2 then
        error("too big", 0)
    end
    return id
end

local function held(id: integer): integer
    local f = open(id)
    local g = open(id + 1)
    return f.id + g.id
end

local function ended(id: integer): nil
    local f = open(id)
    closed = f.id
end

local function failing(id: integer): integer
    local f = open(id)
    local n = check(f.id)
    return n
end

local function temporary(id: integer): integer
    local n = idOf(open(id))
    return n
end

local function paired(id: integer): File, integer
    return File(id = id), id * 2
end

-- The owner of a call's first result.
local function both(id: integer): integer
    local f, twice = paired(id)
    return f.id + twice
end

local function two(id: integer): File, File
    return File(id = id), File(id = id + 1)
end

-- The owner of a call's second result, which no temporary held.
local function second(id: integer): integer
    local f, g = two(id)
    return f.id + g.id
end

-- Known arguments, and a call that makes an owner.
local function known(): integer
    local f = open(3)
    return f.id
end

-- An owner made before a loop, whose calls fail through its release.
local function looping(id: integer): integer
    local f = open(id)
    local total: integer = 0
    for i = 0, id do
        total = total + check(i)
    end
    return total + f.id
end

-- An owner of an arm, released as the function returns from it.
local function nested(id: integer): integer
    if id > 0 then
        local f = open(id)
        return f.id
    end
    return 0
end

-- An owner of an arm, released as the arm ends.
local function arm(id: integer): integer
    local n: integer = 0
    if id > 0 then
        local f = open(id)
        n = f.id
    end
    return n
end

-- An owner of a do block, released as the block ends.
local function block(id: integer): integer
    local n: integer = 0
    do
        local f = open(id)
        n = f.id
    end
    return n
end

-- Owners of each iteration, released at a continue, at a break and as the
-- iteration ends, of a counted loop and of a while loop.
local function counted(id: integer): integer
    local total: integer = 0
    for i = 1, id do
        local f = open(i)
        if i == 2 then
            continue
        end
        if i == 3 then
            break
        end
        total = total + f.id
    end
    return total
end

local function whiling(id: integer): integer
    local i: integer = 0
    local total: integer = 0
    while i < id do
        i = i + 1
        local f = open(i)
        if i == 2 then
            continue
        end
        if i == 3 then
            break
        end
        total = total + f.id
    end
    return total
end

-- A repeat body that opens with a do block whose first statement leaves
-- the loop: the block's owner is released as the block ends (the core
-- fixture's leadblock checks when).
local function leadblock(id: integer): integer
    local n: integer = id
    repeat
        do
            if n > 3 then
                break
            end
            local f = open(n)
            n = f.id + 1
        end
        n = n + closed
    until closed > 5
    return n
end

-- A repeat test reads the body's owner, and a continue goes to it: refused.
local function skipping(id: integer): integer
    local n: integer = 0
    repeat
        local f = open(id)
        n = n + 1
        if n == 1 then
            continue
        end
    until f.id > n
    return n
end

local r = reopen(5)
export const result = held(1) + failing(1) + temporary(2) + both(3) + second(4) + known() + nested(1) + looping(1)
    + arm(1) + block(1) + counted(3) + whiling(3) + skipping(3) + leadblock(1) + r.id
ended(4)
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

-- The program's one module as the real build makes its piece; the whole
-- program routed the same way; and the same program through functiongraph.
local piece
for _, made in ipairs(
    corepiece.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(corepiece.VERSION))
) do
    if made.module.name == NAME then
        piece = made
    end
end
assert(piece, "the program's own piece")
local routed = program.compile(recordfactory.describe({checked()}, NAME), route.profile(tagged.forVersion(8)))
local lowered = program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8))

local function byName(complete)
    local out = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" then
            out[owner.name] = complete.graphs[index]
        end
    end

    return out
end

local function routes()
    local out = {}
    for at, owner in ipairs(piece.owners) do
        out[owner.key] = piece.routes[at]
    end

    return out
end

local function shown(route)
    return type(route) == "table" and table.concat(route, "; ") or tostring(route)
end

local function count(g, wanted)
    local n = 0
    for _, block in ipairs(g.blocks) do
        for _, op in ipairs(block.op) do
            if op == wanted then
                n = n + 1
            end
        end
    end

    return n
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

function M.ownersOfTheBodyAndTemporariesAreTheEvaluators()
    local taken = routes()
    for _, key in ipairs({
        "held",
        "ended",
        "failing",
        "temporary",
        "both",
        "second",
        "known",
        "looping",
        "nested",
        "arm",
        "block",
        "counted",
        "whiling",
        "leadblock"
    }) do
        test.eq(taken[key], true, key .. ": " .. shown(taken[key]))
    end
end

function M.otherCleanupConstructsAreRefusedByName()
    local taken = routes()
    local skips = "continue in a repeat whose body declares an owner"
    for key, what in pairs({reopen = "returned owner", skipping = skips}) do
        local reasons = taken[key]
        test.eq(type(reasons), "table", key .. ": " .. shown(reasons))
        local first = reasons[1]
        assert(first:find(cleanups.REFUSAL .. ": " .. what, 1, true), key .. ": " .. first)
    end
    -- The summary counts each construct as its own kind.
    local made = route.summary(NAME, {piece})
    local kinds = {}
    for _, entry in ipairs(made.reasons) do
        kinds[entry.reason] = entry.count
    end
    test.eq(kinds[cleanups.REFUSAL .. ": returned owner"], 1, "reopen")
    test.eq(kinds[cleanups.REFUSAL .. ": " .. skips], 1, "skipping")
    test.eq(kinds[cleanups.REFUSAL], nil, "no function is refused for acquiring cleanups alone")
end

-- Each path out releases what is live there, once: the evaluator's graph
-- destroys each owner on every return and failure edge it is live on, and
-- nothing else. functiongraph, which also tests at run time the owners it
-- already knows are not live, destroys at least as often.
local PATHS = {
    -- f on the failure edge of the second open; f and g on return.
    held = 1 + 2,
    -- f as the body ends.
    ended = 1,
    -- f on check's failure edge and on return.
    failing = 1 + 1,
    -- The temporary on idOf's failure edge and as its statement ends.
    temporary = 1 + 1,
    -- f on return.
    both = 1,
    -- f and g, the call's second result, on return.
    second = 2,
    known = 1,
    -- f on the failure edge of the loop's check and on return.
    looping = 1 + 1,
    -- f on the arm's return.
    nested = 1,
    -- f as the arm ends, and as the block ends.
    arm = 1,
    block = 1,
    -- f at the continue, at the break and as the iteration ends.
    counted = 3,
    whiling = 3,
    -- f as the block ends.
    leadblock = 1
}

function M.everyPathOutReleases()
    local evaluated, functiongraph = byName(routed), byName(lowered)
    for name, paths in pairs(PATHS) do
        local destroys = count(evaluated[name], "Destroy")
        test.eq(destroys, paths, name)
        assert(destroys <= count(functiongraph[name], "Destroy"), name .. " destroys more than functiongraph")
    end
end

function M.callsThatMakeOwnersAreMade()
    assert(invokes(byName(routed).known) >= 1, "open(3) runs when the program does")
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(routed.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(routed, 8))
end

return M
