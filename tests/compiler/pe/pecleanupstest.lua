-- Owners released by the partial evaluator: a function whose locals bind
-- affine values, or whose statements make owning temporaries, is built by
-- the evaluator with the tagged profile's cleanup variant, which releases
-- each owner as the function returns, ends or fails, as its scope ends or a
-- break or continue leaves it, and each temporary as its statement ends;
-- an owner dropped releases at the drop, and one refilled releases its new
-- value. Every other cleanup construct is refused by name, and
-- `functiongraph` builds that function. The core runs a fixture built both
-- ways (tests/core/guests/run.lua, cases peCleanups and peCleanupsLowered)
-- and holds both to one result, which records the order the owners closed in.
-- Closures that take what they capture, adopted owners, fields taken out
-- of a record and owners a protected call answers are the evaluator's too.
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

-- A returned owner, which passes to the caller.
local function reopen(id: integer): File
    return open(id)
end

local function idOf(borrows f: File): integer
    return f.id
end

local function consume(takes f: File): integer
    local n = f.id
    f:close()
    return n
end

-- A file that holds the file it is given.
local record Holder is own.Closeable
    inner: File

    function close(takes self): nil
        local state = @unsafe own.release(self)
        closed = closed * 10 + state.inner.id
    end
end

-- A local owner returned, after a call borrowed it.
local function kept(id: integer): File
    local f = open(id)
    local n = idOf(f)
    closed = n
    return f
end

-- An owner moved to another local, which releases it.
local function moved(id: integer): integer
    local f = open(id)
    local g = f
    return g.id
end

-- An owner moved into a call, and a fresh one a call takes.
local function given(id: integer): integer
    local f = open(id)
    local n = consume(f)
    return n + consume(open(id + 1))
end

-- An owner moved into a call on one path only, released where it is
-- still live.
local function maybe(id: integer): integer
    local f = open(id)
    local n: integer = 0
    if id > 1 then
        n = consume(f)
    end
    return n
end

-- A record that takes the fresh file its field is given.
local function wrapped(id: integer): integer
    local h = Holder(inner = open(id))
    return h.inner.id
end

local function check(id: integer): integer
    if id > 2 then
        error("too big", 0)
    end
    return id
end

local record Faulty is own.Closeable
    id: integer

    function close(takes self): nil
        local state = @unsafe own.release(self)
        closed = closed * 10 + state.id
        error("faulty", 0)
    end
end

local function verify(borrows f: File): nil
    check(f.id)
end

local function mark(borrows f: File): nil
    closed = closed * 10 + f.id
end

-- An owner own.attemptall takes, which ends with its steps.
local function attempted(id: integer): integer
    local g = open(id + 5)
    local f = open(id)
    own.attemptall(f, verify, mark)
    return g.id
end

-- An owner returned while another raises as it is released.
local function retained(id: integer): File
    local f = open(id)
    local b = Faulty(id = id + 1)
    closed = b.id
    return f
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

-- A repeat test reads the body's owner, and a continue goes to it, past
-- an owner the body declares after it.
local function skipping(id: integer): integer
    local n: integer = 0
    repeat
        local f = open(id)
        n = n + 1
        if n == 1 then
            continue
        end
        local g = open(id + 1)
        n = n + g.id - id - 1
    until f.id > n
    return n
end

-- An owner refilled in an assignment among several, by its own value.
local function several(id: integer): integer
    local f = open(id)
    local n = consume(f)
    f, n = open(id + 1), n + 1
    return n + f.id
end

-- One refilled by a call that gives every target a result.
local function spread(id: integer): integer
    local f = open(id)
    local n = consume(f)
    f, n = paired(id + 1)
    return n + f.id
end

-- Files an iterator hands out, one an iteration.
local function files(n: integer): (function(any, integer): (integer?, File?), any, integer)
    return function(_: any, i: integer): (integer?, File?)
        if i >= n then
            return nil, nil
        end
        return i + 1, open(i + 1)
    end, nil, 0
end

-- Each released as its iteration ends, at the break and on check's
-- failure edge.
local function iterated(id: integer): integer
    local total: integer = 0
    for i, f in files(id) do
        if i > 2 then
            break
        end
        if f ~= nil then
            total = total + check(f.id)
        end
    end
    return total
end

-- Tokens a cleanup function releases, which a table built for a taking
-- call holds: the callee takes them with it.
local record Token
    n: integer
end

local function spend(takes token: Token): nil
    closed = closed * 10 + token.n
end

local type Held = affine(Token, spend)

local function hold(n: integer): Held
    return @unsafe own.adopt<Held>(Token(n = n))
end

local function consumeall(takes hs: {Token}): integer
    local n: integer = 0
    for _, h in ipairs(hs) do
        n = n * 10 + h.n
    end
    return n
end

-- A named owner and a fresh one, handed in a table to a taking call.
local function bundled(id: integer): integer
    local h = hold(id)
    return consumeall({h, hold(id + 1)})
end

-- The first of a table's fresh owners, released where making the second
-- raises.
local function bundling(id: integer): integer
    return consumeall({hold(id), hold(check(id))})
end

-- An or-exit in a function that holds an owner: refused.
local function exiting(id: integer?): integer?
    local f = open(1)
    local n = id or return
    return n + f.id
end

-- A do expression returned: each yield returns its value, read before the
-- file closes, and a file the do expression opens closes first.
local function picked(id: integer): integer
    local f = open(id)
    return do
        if id > 1 then
            yield f.id * 10
        end
        local g = open(id + 1)
        yield f.id * 10 + g.id
    end
end

-- A switch returned: each arm returns its value the same way.
local function selected(id: integer): integer
    local f = open(id)
    return switch id do
        case 1 -> f.id * 10
        else -> f.id
    end
end

-- An owner dropped, released at the drop and not again.
local function dropped(id: integer): integer
    local f = open(id)
    local n = f.id
    own.drop(f)
    return n
end

-- An owner dropped on one path only, released where it was not as the
-- function returns.
local function dropping(id: integer): integer
    local f = open(id)
    if id > 1 then
        own.drop(f)
    end
    return id
end

-- A fresh owner dropped.
local function droppedFresh(id: integer): integer
    own.drop(open(id))
    return id
end

-- An owner moved out, then given a fresh file, which it releases.
local function refilled(id: integer): integer
    local f = open(id)
    local n = consume(f)
    f = open(id + 1)
    return n + f.id
end

-- An owner moved out, then given another local's file.
local function handed(id: integer): integer
    local g = open(id)
    local f = open(id + 1)
    local n = consume(f)
    f = g
    return n + f.id
end

-- An owner lent through a borrow.
local function lent(id: integer): integer
    local f = open(id)
    return idOf(own.borrow(f))
end

-- A closure that takes the file it captures, which closes as it runs.
local function captured(id: integer): integer
    local f = open(id)
    local run = function(): integer takes (f)
        return consume(f)
    end
    return run()
end

-- One that never runs, which closes the file as it is released.
local function uncalled(id: integer): integer
    local f = open(id)
    local run = function(): integer takes (f)
        return consume(f)
    end
    return id
end

-- A file made an owner again from what it was released into.
local function adopted(id: integer): integer
    local raw = @unsafe own.release(open(id))
    local f = @unsafe own.adopt<File>(raw)
    return f.id
end

-- A box whose file may be taken out of it, which then closes without it.
local record Box is own.Closeable
    inner: File?
    id: integer

    function close(takes self): nil
        local inner = self.inner
        self.inner = nil
        if inner ~= nil then
            consume(inner)
        end
        local state = @unsafe own.release(self)
        closed = closed * 10 + state.id
    end
end

-- The box's file taken out into a local, which a call then takes.
local function unboxed(id: integer): integer
    local b = Box(inner = open(id), id = id + 1)
    local f = b.inner
    local n: integer = 0
    if f ~= nil then
        n = consume(f)
    end
    return n + b.id
end

-- The box's file taken out by a call, and the box given another.
local function reboxed(id: integer): integer
    local b = Box(inner = open(id), id = id + 1)
    if b.inner == nil then
        return 0
    end
    local n = consume(b.inner)
    b.inner = open(id + 2)
    return n + b.id
end

-- A file a protected call answers, owned only where the call succeeded.
local function answered(id: integer): integer
    local ok, f = pcall(open, id)
    if ok then
        return f.id
    end
    return 0
end

local r = reopen(5)
local k = kept(6)
export const result = held(1) + failing(1) + temporary(2) + both(3) + second(4) + known() + nested(1) + looping(1)
    + arm(1) + block(1) + counted(3) + whiling(3) + skipping(3) + leadblock(1) + r.id + k.id + moved(1) + given(1)
    + maybe(1) + wrapped(1) + dropped(1) + dropping(1) + droppedFresh(1) + refilled(1) + handed(1) + lent(1)
    + captured(1) + uncalled(1) + adopted(1) + unboxed(1) + reboxed(1) + answered(1) + attempted(1)
    + several(1) + spread(1) + iterated(4) + (exiting(1) ?? 0)
    + picked(1) + selected(1)
    + bundled(1) + bundling(1)
local t = retained(1)
ended(4)
]]

local function checked(source)
    local parsed = parser.parse(source or SOURCE, PATH)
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
        "skipping",
        "leadblock",
        "reopen",
        "kept",
        "moved",
        "given",
        "maybe",
        "wrapped",
        "dropped",
        "dropping",
        "droppedFresh",
        "refilled",
        "several",
        "spread",
        "iterated",
        "bundled",
        "bundling",
        "handed",
        "lent",
        "captured",
        "uncalled",
        "adopted",
        "unboxed",
        "reboxed",
        "answered",
        "attempted",
        "retained",
        "picked",
        "selected"
    }) do
        test.eq(taken[key], true, key .. ": " .. shown(taken[key]))
    end
    -- So are the closures, those that take what they capture included.
    for key, route in pairs(taken) do
        -- The module's initializer, which acquires cleanups, among them.
        if route ~= false then
            test.eq(route, true, tostring(key) .. ": " .. shown(route))
        end
    end
end

-- Each `close` takes its record apart with `own.release`.
function M.releasesAreTheEvaluators()
    local closes = 0
    for key, taken in pairs(routes()) do
        if tostring(key):find("close", 1, true) then
            closes = closes + 1
            test.eq(taken, true, tostring(key) .. ": " .. shown(taken))
        end
    end
    test.eq(closes, 4, "File's close, Holder's, Box's and Faulty's")
end

-- An or-exit in a function that holds an owner is the evaluator's, and
-- releases the owner on the exit as functiongraph does.
function M.orExitsThatReleaseAreTheEvaluators()
    test.eq(routes().exiting, true)
    local mine = byName(routed).exiting
    assert(count(mine, "Destroy") > 0, "exiting releases f")
    assert(count(byName(lowered).exiting, "Destroy") >= count(mine, "Destroy"), "functiongraph releases f as often")
end

-- No function is refused for a cleanup construct.
function M.nothingIsRefused()
    local made = route.summary(NAME, {piece})
    for _, entry in ipairs(made.reasons) do
        assert(not entry.reason:find(cleanups.REFUSAL, 1, true), entry.reason)
    end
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
    -- f on g's open's failure edge; then g, tested since the continue
    -- skipped it, and f as the iteration ends after the test, on the path
    -- that leaves and on the one that goes round.
    skipping = 1 + 2 + 2,
    -- f as the block ends.
    leadblock = 1,
    -- The returned file is the caller's: none.
    reopen = 0,
    -- f on idOf's failure edge, and not on return.
    kept = 1,
    -- g on return; f, moved to g, never.
    moved = 1,
    -- Neither file: each is the call's that takes it, before any call can
    -- fail.
    given = 0,
    -- f where the arm did not take it, as the function returns.
    maybe = 1,
    -- h on return; the construction takes the open's file before anything
    -- can fail.
    wrapped = 1,
    -- f at the drop, and not on return; and, since a function that drops
    -- asks whether a release failed where `functiongraph` does, where the
    -- open's statement ends.
    dropped = 1 + 1,
    -- f at the drop, and where it was not dropped, on return; and where the
    -- open's statement ends, as in `dropped`.
    dropping = 1 + 1 + 1,
    -- The fresh file at the drop, and not as the statement ends.
    droppedFresh = 1,
    -- f's new file on return; the first, consume's, never.
    refilled = 1,
    -- The same, refilled among several targets.
    several = 1,
    -- f's new file, the call's, on return.
    spread = 1,
    -- f as the iteration ends, at the break and on check's failure edge.
    iterated = 3,
    -- h on the failure edge of the second hold; then neither, the call's.
    bundled = 1,
    -- The first hold's token on check's failure edge and on the second
    -- hold's.
    bundling = 1 + 1,
    -- g on the second open's failure edge and on consume's; then f, given
    -- g's file, on return.
    handed = 1 + 1 + 1,
    -- f on idOf's failure edge and on return.
    lent = 1 + 1,
    -- f on the failure edge of the call that makes run, before run takes
    -- it; run, which its own call takes, never.
    captured = 1,
    -- f on the failure edge of the call that makes run, and run on return.
    uncalled = 1 + 1,
    -- f on return.
    adopted = 1,
    -- b on consume's failure edge and on return; f, nil wherever the arm
    -- did not take it, holds nothing to release.
    unboxed = 1 + 1,
    -- b on the early return, consume's and the open's failure edges and return.
    reboxed = 1 + 1 + 1 + 1,
    -- f, live where the call succeeded, on each return.
    answered = 1 + 1,
    -- g on the failure edges of f's open, of each protected step and of the
    -- attempt raising again, and on return; f is the attempt's before
    -- anything can fail.
    attempted = 5,
    -- b on return; f on b's release's failure edge.
    retained = 2,
    -- f on the first yield's return and on the second open's failure edge;
    -- g, then f, on the second yield's.
    picked = 1 + 1 + 2,
    -- f on each arm's return.
    selected = 2
}

-- Where an owner is moved on some paths only, whether it is live there is
-- a value of the graph that the release tests, as functiongraph's flag is.
function M.ownerMovedOnSomePathsIsTestedWhereThePathsMeet()
    local g = byName(routed).maybe
    local branches = 0
    for _, block in ipairs(g.blocks) do
        if block.term.kind == "branch" then
            branches = branches + 1
        end
    end
    -- The arm's test, and the release's.
    assert(branches >= 2, "maybe tests f's flag: " .. branches)
end

function M.everyPathOutReleases()
    local evaluated, functiongraph = byName(routed), byName(lowered)
    for name, paths in pairs(PATHS) do
        local destroys = count(evaluated[name], "Destroy")
        test.eq(destroys, paths, name)
        assert(destroys <= count(functiongraph[name], "Destroy"), name .. " destroys more than functiongraph")
    end
end

-- Compiles `body`, functions appended to the fixture's opening, routed and
-- through functiongraph alone, and answers each function's graph by name
-- both ways with the route each took.
local function bothWays(body)
    local head = SOURCE:sub(1, (SOURCE:find("\n-- A file that holds the file it is given.", 1, true)))
    local chosen = route.profile(tagged.forVersion(8))
    local mine = program.compile(recordfactory.describe({checked(head .. body)}, NAME), chosen)
    local theirs = program.compile(recordfactory.describe({checked(head .. body)}, NAME), tagged.forVersion(8))
    local taken = {}
    for _, owner in ipairs(mine.catalog.owners) do
        if owner.kind == "function" then
            taken[owner.name] = chosen.routes[owner]
        end
    end

    return byName(mine), byName(theirs), taken
end

-- Each function of `body` is the evaluator's, which destroys an owner
-- where functiongraph does and no more often: functiongraph also tests at
-- run time the owners it already knows are not live.
local function releasesAsFunctiongraph(body, names)
    local mine, theirs, taken = bothWays(body)
    for _, name in ipairs(names) do
        test.eq(taken[name], true, name .. ": " .. shown(taken[name]))
        local destroys = count(mine[name], "Destroy")
        assert(destroys > 0, name .. " releases nothing")
        assert(destroys <= count(theirs[name], "Destroy"), name .. " destroys more than functiongraph")
        test.eq(invokes(mine[name]) > 0, invokes(theirs[name]) > 0, name .. " calls")
    end
end

-- An owner a do expression yields or a switch gives passes to the local
-- that binds the value, to the moved owner it refills or to the caller, as
-- functiongraph transfers it; the function that holds it is built, where
-- a refusal would fail the build (`route`).
function M.ownersADoExpressionOrASwitchGivesPassOn()
    releasesAsFunctiongraph(
        [[
local function yielding(id: integer): integer
    local f = do
        yield open(id)
    end
    return f.id
end

local function moving(id: integer): integer
    local f = do
        local g = open(id)
        local h = open(id + 1)
        if id > 1 then
            yield h
        end
        yield g
    end
    return f.id
end

local function giving(id: integer): File
    local n = id + 1
    return do
        local g = open(id)
        yield open(n)
    end
end

local function choosing(id: integer): File
    local f = open(id + 4)
    return switch id do
        case 1 -> open(1)
        case 2 -> f
        else -> open(2)
    end
end

local function switching(id: integer): integer
    local f = switch id do
        case 1 -> open(1)
        case 2 -> do
            local g = open(2)
            yield g
        end
        else -> open(3)
    end
    return f.id
end

local function refilling(id: integer): integer
    local f = open(id)
    local n = consume(f)
    f = switch id do
        case 1 -> open(4)
        else -> open(5)
    end
    local m = consume(f)
    f = do
        yield open(id + 5)
    end
    return n + m + f.id
end
]],
        {"yielding", "moving", "giving", "choosing", "switching", "refilling"}
    )
end

-- A fresh owner a `for`'s controls or a `repeat`'s test make is released
-- after the loop or as the test ends, and a moved owner assigned nil among
-- more values than targets stays moved, as in functiongraph.
function M.temporariesOfLoopControlsAreReleased()
    releasesAsFunctiongraph(
        [[
local function bounded(id: integer): integer
    local n: integer = 0
    for i = 1, idOf(open(id)) do
        n = n + i
    end
    return n
end

local function tested(id: integer): integer
    local n: integer = 0
    repeat
        n = n + 1
    until idOf(open(n)) >= id
    return n
end

local function upto(n: integer): (function(any, integer): integer?, any, integer)
    return function(_: any, i: integer): integer?
        if i >= n then
            return nil
        end
        return i + 1
    end, nil, 0
end

local function listed(id: integer): integer
    local n: integer = 0
    for i in upto(idOf(open(id))) do
        n = n + i
    end
    return n
end

local function emptied(id: integer): integer
    local f: File? = open(id)
    local n: integer = 0
    if f ~= nil then
        n = consume(f)
    end
    f, n = nil, 2, idOf(open(1))
    return n
end
]],
        {"bounded", "tested", "listed", "emptied"}
    )
end

-- `own.partition` in a function that holds an owner: the parts are views
-- of a buffer that stays its holder's.
function M.partitionsInAFunctionThatHoldsOwnersAreTheEvaluators()
    releasesAsFunctiongraph(
        [[
local record Buffer
    count: integer
end

local record Part
    first: integer
    count: integer
end

local function bound(exclusive buffer: Buffer, mid: integer): integer
    local f = open(mid)
    @unsafe do
        local left, right = own.partition(
            buffer,
            Part(first = 1, count = mid),
            Part(first = mid + 1, count = buffer.count - mid)
        )
        return left.first + left.count + right.first + right.count + f.id
    end
end
]],
        {"bound"}
    )
end

-- What functiongraph refuses too stays refused, by its refusal: an owning
-- temporary in a condition only some paths evaluate.
function M.temporariesInAConditionAreRefusedAsFunctiongraphRefusesThem()
    local head = SOURCE:sub(1, (SOURCE:find("\n-- A file that holds the file it is given.", 1, true)))
    local body = "local function testing(id: integer): integer\n    if idOf(open(id)) > 1 then\n"
        .. "        return 1\n    end\n    return 0\nend\n"
    local ok, problem = pcall(
        program.compile,
        recordfactory.describe({checked(head .. body)}, NAME),
        route.profile(tagged.forVersion(8))
    )
    test(not ok, "built")
    test(tostring(problem):find("owning temporaries in a condition", 1, true), tostring(problem))
    ok, problem = pcall(program.compile, recordfactory.describe({checked(head .. body)}, NAME), tagged.forVersion(8))
    test(not ok, "functiongraph built it")
    test(tostring(problem):find("owning temporaries in a condition", 1, true), tostring(problem))
end

function M.callsThatMakeOwnersAreMade()
    assert(invokes(byName(routed).known) >= 1, "open(3) runs when the program does")
end

-- The operation of graph `g` that makes `value`, and its arguments.
local function made(g, value)
    for _, block in ipairs(g.blocks) do
        for at, dst in ipairs(block.dst) do
            if dst == value and dst ~= 0 then
                return block.op[at], block.args[at]
            end
        end
    end
end

-- The string a core library call `id` is given as its key in graph `g`,
-- for each such call, and the operation and arguments that make the value
-- it is given after the key.
local function keyed(g, id)
    local out = {}
    for _, block in ipairs(g.blocks) do
        for at, op in ipairs(block.op) do
            if op == "LibCall" and block.args[at][1] == id then
                local key, pooled = made(g, block.args[at][2])
                test.eq(key, "K")
                local constant = g.constants[pooled[1] + 1]
                test.eq(constant.kind, "str")
                local value, args = made(g, block.args[at][3])
                out[#out + 1] = {key = constant.value, op = value, args = args}
            end
        end
    end

    return out
end

-- The graphs of `complete`'s program: its module initializer's, and its
-- functions' by name with the owner each is.
local function owned(complete)
    local initializer, functions, ids = nil, {}, {}
    for index, owner in ipairs(complete.catalog.owners) do
        local g = complete.graphs[index]
        if owner.kind == "module" and owner.scope.name == NAME then
            initializer = g
        elseif owner.kind == "function" and g.module == NAME then
            functions[owner.name], ids[owner.name] = g, owner.id
        end
    end

    return initializer, functions, ids
end

-- A function a type names as its cleanup (`affine(Token, spend)`) is found
-- by its key where an owner of that type is released: an initializer the
-- evaluator builds sets it there as it binds the function, as
-- functiongraph's does: under the key `release` looks it up by, and the
-- closure of `spend` itself. The initializer here holds no owner, so it is
-- the evaluator's; case peCleanups runs `bundling` to that release.
function M.theInitializerRegistersTheCleanupFunctionsTypesName()
    local source = [[
module pecleanups

local record Token
    n: integer
end

local spent: integer = 0

local function spend(takes token: Token): nil
    spent = spent * 10 + token.n
end

local type Held = affine(Token, spend)

local function hold(n: integer): Held
    return @unsafe own.adopt<Held>(Token(n = n))
end

local function release(n: integer): nil
    local held = hold(n)
end

-- One that names itself, so is read through its own cell.
local function drain(takes token: Token): nil
    local again = drain
    spent = spent * 10 + token.n
end

local type Drained = affine(Token, drain)

-- One exported.
export function settle(takes token: Token): nil
    spent = spent * 10 + token.n
end

local type Settled = affine(Token, settle)

export const result = spent
]]
    local built
    for _, made in ipairs(
        corepiece.compile(recordfactory.describe({checked(source)}, NAME), tagged.forVersion(corepiece.VERSION))
    ) do
        if made.module.name == NAME then
            built = made
        end
    end
    -- The piece's first owner is its module initializer.
    test.eq(built.routes[1], true)
    local evaluated = program.compile(
        recordfactory.describe({checked(source)}, NAME),
        route.profile(tagged.forVersion(8))
    )
    local graphed = program.compile(recordfactory.describe({checked(source)}, NAME), tagged.forVersion(8))
    local library = require("nupp.compiler.vm.corelibrary")
    for _, complete in ipairs({graphed, evaluated}) do
        local initializer, functions, ids = owned(complete)
        local sets = keyed(initializer, library.id("CLEANUP_SET"))
        test.eq(#sets, 3)
        -- Each value set is the closure of the function its key names: a
        -- closure's first argument is the owner it runs.
        local keys = {}
        for _, set in ipairs(sets) do
            local name = set.key:match("(%a+)$")
            test.eq(set.op .. " of " .. name, "Closure of " .. name)
            test.eq(set.args[1], ids[name])
            keys[name] = set.key
        end
        test(keys.spend and keys.drain and keys.settle, "a cleanup function is not set")
        -- The owner `release` holds is released by that key.
        local gets = keyed(functions.release, library.id("CLEANUP_GET"))
        test(#gets >= 1, "release looks no cleanup function up")
        for _, get in ipairs(gets) do
            test.eq(get.key, keys.spend)
        end
    end
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(routed.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(routed, 8))
end

return M
