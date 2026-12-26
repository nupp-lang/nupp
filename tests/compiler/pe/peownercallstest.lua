-- An owner handed to a call closes exactly once: where the function called
-- returns, where it raises before or after it takes the owner into its own
-- hands, and where it closes the owner itself. So does one handed on by
-- `pcall`, `xpcall`, `coroutine.resume`, `coroutine.wrap` or a generic
-- function, which runs the function that takes it.
local test = require("assert")
local corechunk = require("nupp.compiler.vm.corechunk")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local M = {}

local NAME = "peownercalls.nupp"

-- What opens (`o1`), reads (`u1`) and closes (`c1`) an owner, and functions
-- that take one.
local PRELUDE = [[
local log: {string} = {}
local record H
    id: integer
end
local function close(takes h: H): nil
    log[#log + 1] = "c" .. h.id
end
local function open(id: integer): affine(H, close)
    log[#log + 1] = "o" .. id
    return H(id)
end
local function use(borrows h: H): integer
    log[#log + 1] = "u" .. h.id
    return h.id
end
local function say(...: any): nil
    local values = table.pack(...)
    for i = 1, values.n do
        log[#log + 1] = tostring(values[i])
    end
end
local function fail(why: string): integer
    error(why, 0)
end
local function handler(problem: unknown): string
    log[#log + 1] = "h"
    return "handled " .. tostring(problem)
end
-- Reads the owner, then closes it.
local function eat(takes h: affine(H, close)): integer
    local n = use(h)
    own.drop(h)
    return n
end
-- Closes the owner by its terminal.
local function shut(takes h: affine(H, close)): integer
    close(h)
    return 7
end
-- Raises with the owner still in its parameter.
local function early(takes h: affine(H, close)): integer
    local n = fail("early")
    own.drop(h)
    return n
end
-- Raises with the owner in a local of its own.
local function late(takes h: affine(H, close)): integer
    local held = h
    use(held)
    local n = fail("late")
    own.drop(held)
    return n
end
-- Raises with nothing left to close.
local function spent(takes h: affine(H, close)): integer
    own.drop(h)
    return fail("spent")
end
local function keep(takes h: affine(H, close)): affine(H, close)
    return h
end
local function two(n: integer, takes a: affine(H, close), takes b: affine(H, close)): integer
    own.drop(a)
    return n + fail("two") + eat(b)
end
local function run<A..., R...>(scoped f: function(A...): R..., ...: A...): R...
    return f(...)
end
local record Reader
    n: integer
    function eat(self, takes h: affine(H, close)): integer
        return eat(h) + self.n
    end
    function early(self, takes h: affine(H, close)): integer
        local n = fail("method")
        own.drop(h)
        return n + self.n
    end
end
-- A record that owns through its fields, which its taker closes one by one.
local record Pair
    a: affine(H, close)
    b: affine(H, close)
end
local function each(takes p: Pair): integer
    own.drop(p.a)
    own.drop(p.b)
    return 1
end
local function first(takes p: Pair): integer
    own.drop(p.a)
    local n = fail("first")
    own.drop(p.b)
    return n
end
-- A record its own cleanup closes, which an optional field leaves.
local record Case is own.Closeable
    h: affine(H, close)?

    function close(takes self): nil
        log[#log + 1] = self.h == nil and "empty" or "full"
        if self.h ~= nil then
            own.drop(self.h)
        end
    end
end
local function unpacked(takes c: Case): integer
    if c.h ~= nil then
        eat(c.h)
    end
    return fail("unpacked")
end
-- A record whose constructor takes an owner, which its own cleanup closes.
local record Box
    h: affine(H, close)
    n: integer
    constructor(self, takes h: affine(H, close), n: integer): affine(Box, Box.fin)
        self.h = h
        self.n = n > 0 and n or fail("box")
    end
    function fin(takes self): nil
        log[#log + 1] = "b" .. self.n
        close(self.h)
    end
end
-- Ones whose constructors open theirs.
local record Opened
    h: affine(H, close)
    constructor(self): affine(Opened, Opened.fin)
        self.h = open(1)
        log[#log + 1] = "built"
    end
    function fin(takes self): nil
        close(self.h)
    end
end
-- Ones whose constructors raise once they have stored theirs.
local record StoresFresh
    h: affine(H, close)
    constructor(self): affine(StoresFresh, StoresFresh.fin)
        self.h = open(1)
        fail("stored")
    end
    function fin(takes self): nil
        close(self.h)
    end
end
local record StoresLocal
    a: affine(H, close)
    b: affine(H, close)
    constructor(self): affine(StoresLocal, StoresLocal.fin)
        do
            local o = open(1)
            self.a = o
        end
        self.b = do yield open(2) end
        fail("stored")
    end
    function fin(takes self): nil
        close(self.a)
        close(self.b)
    end
end
local record Moved
    h: affine(H, close)
    constructor(self): affine(Moved, Moved.fin)
        local o = open(1)
        self.h = o
        log[#log + 1] = "built"
    end
    function fin(takes self): nil
        close(self.h)
    end
end
]]

-- Each of `cases`, a name, the body of a function and what it logs, in a
-- program of them all.
local function closeOnce(cases)
    local parts = {PRELUDE, "local answers: {string} = {}\n"}
    for _, case in ipairs(cases) do
        parts[
            #parts + 1
        ] = "do\nlocal function f(yes: boolean): any\n" .. case[
            2
        ]
            .. "\nend\nlog = {}\nlocal ran = pcall(f, true)\n"
            .. "answers[#answers + 1] = table.concat(log, \" \") .. (ran and \"\" or \" raised\")\nend\n"
    end
    parts[#parts + 1] = "return table.concat(answers, \"\\n\")\n"
    local bytes, problem = corechunk.compileProgram(table.concat(parts), NAME, "@" .. NAME, "main")
    assert(bytes, problem)
    local answers = {}
    for answer in (load(bytes, "@" .. NAME, "b") .. "\n"):gmatch("(.-)\n") do
        answers[#answers + 1] = answer
    end
    local differing = {}
    for index, case in ipairs(cases) do
        if answers[index] ~= case[3] then
            differing[#differing + 1] = case[1] .. ": " .. tostring(answers[index]) .. " for " .. case[3]
        end
    end
    test.eq(#differing, 0, table.concat(differing, "\n"))
end

function M.anOwnerGivenToAProtectedCallClosesOnce()
    closeOnce({
        {"fresh", "say(pcall(eat, open(1)))", "o1 u1 c1 true 1"},
        {"named", "local o = open(1) say(pcall(eat, o))", "o1 u1 c1 true 1"},
        {"byItsTerminal", "say(pcall(shut, open(1)))", "o1 c1 true 7"},
        {"raisesBefore", "say(pcall(early, open(1)))", "o1 c1 false early"},
        {"raisesAfter", "local o = open(1) say(pcall(late, o))", "o1 u1 c1 false late"},
        {"raisesSpent", "say(pcall(spent, open(1)))", "o1 c1 false spent"},
        {"oneOfTwo", "local o = open(1) say(pcall(two, 1, o, open(2)))", "o1 o2 c1 c2 false two"},
        {"handedBack", "local ok, h = pcall(keep, open(1)) if ok then say(use(h)) end", "o1 u1 1 c1"},
        {"handled", "say(xpcall(eat, handler, open(1)))", "o1 u1 c1 true 1"},
        {"handledBefore", "say(xpcall(early, handler, open(1)))", "o1 h c1 false handled early"},
        {"handledAfter", "local o = open(1) say(xpcall(late, handler, o))", "o1 u1 h c1 false handled late"},
        {"inALoop", "for i = 1, 2 do pcall(eat, open(i)) end", "o1 u1 c1 o2 u2 c2"},
        {"returned", "return pcall(eat, open(1))", "o1 u1 c1"},
        {"chosen", "local g = yes and eat or shut say(pcall(g, open(1)))", "o1 u1 c1 true 1"},
        {"ofAMethod", "local r = Reader(1) say(pcall(r.eat, r, open(1)))", "o1 u1 c1 true 2"},
        {"lent", "local o = open(1) say(pcall(use, o)) say(\"after\")", "o1 u1 true 1 after c1"},
        {"argumentRaises", "say(pcall(function(): any return pcall(eat, open(fail(\"id\"))) end))", "false id"}
    })
end

function M.anOwnerGivenToACoroutineClosesOnce()
    local co = "local co = coroutine.create(eat) "
    closeOnce({
        {"fresh", co .. "say(coroutine.resume(co, open(1)))", "o1 u1 c1 true 1"},
        {"named", co .. "local o = open(1) say(coroutine.resume(co, o))", "o1 u1 c1 true 1"},
        {"raises", "local co = coroutine.create(early) say(coroutine.resume(co, open(1)))", "o1 c1 false early"},
        {"dead", co .. "coroutine.close(co) coroutine.resume(co, open(1)) say(\"after\")", "o1 c1 after"},
        {
            "deadNamed",
            co .. "coroutine.close(co) local o = open(1) coroutine.resume(co, o) say(\"after\")",
            "o1 after c1"
        },
        {
            "dies",
            co .. "for i = 1, 2 do say(coroutine.resume(co, open(i))) end",
            "o1 u1 c1 true 1 o2 c2 false cannot resume dead coroutine"
        },
        {"wrapped", "local w = coroutine.wrap(eat) say(w(open(1)))", "o1 u1 c1 1"},
        {"wrappedProtected", "local w = coroutine.wrap(eat) say(pcall(w, open(1)))", "o1 u1 c1 true 1"},
        {"wrappedRaises", "local w = coroutine.wrap(early) say(pcall(w, open(1)))", "o1 c1 false early"},
        {
            "deadOnOnePath",
            co .. "coroutine.close(co) local ok = yes ? coroutine.resume(co, do yield open(1) end) : true say(ok)",
            "o1 c1 false"
        }
    })
end

-- A wrapped function whose coroutine is dead, running or normal raises and
-- takes nothing.
function M.anOwnerAWrappedCoroutineCannotTakeClosesOnce()
    local dead = "local w = coroutine.wrap(shut) w(open(1)) "
    local why = "cannot resume dead coroutine"
    -- `@` is called in a coroutine that is `w`'s own, or that one's resumer.
    local inside = "local w: any = nil local function body(takes h: affine(H, close)): integer"
        .. " local v: function(takes h: affine(H, close)): integer = w @ return eat(h) end"
        .. " const made = coroutine.wrap(body) w = made say(made(open(1)))"
    local running = inside:gsub("@", "say((pcall(v, open(2))))")
    local normal = inside:gsub(
        "@",
        "const inner = coroutine.wrap(function(): integer say((pcall(v, open(2)))) return 0 end) inner()"
    )
    closeOnce({
        {"fresh", dead .. "say(pcall(w, open(2)))", "o1 c1 o2 c2 false " .. why},
        {"named", dead .. "local o = open(2) say(pcall(w, o)) say(\"after\")", "o1 c1 o2 false " .. why .. " after c2"},
        {"yielded", dead .. "say(pcall(w, do yield open(2) end))", "o1 c1 o2 c2 false " .. why},
        {"onOnePath", dead .. "say((yes ? pcall(w, do yield open(2) end) : true))", "o1 c1 o2 c2 false"},
        {"handled", dead .. "say((xpcall(w, handler, open(2))))", "o1 c1 o2 c2 h false"},
        {"direct", dead .. "say((pcall(function(): any local o = open(2) return w(o) end)))", "o1 c1 o2 c2 false"},
        {"generic", dead .. "say((pcall(function(): any return run(w, open(2)) end)))", "o1 c1 o2 c2 false"},
        {
            "through",
            dead
            .. "local function g(f: function(takes h: affine(H, close)): integer,"
            .. " takes h: affine(H, close)): integer return f(h) end"
            .. " say((pcall(function(): any return g(w, open(2)) end)))",
            "o1 c1 o2 c2 false"
        },
        {
            "startsADeadOne",
            dead .. "local co = coroutine.create(w) say((coroutine.resume(co, open(2))))",
            "o1 c1 o2 c2 false"
        },
        {
            "again",
            "local w = coroutine.wrap(shut) for i = 1, 3 do say((pcall(w, open(i)))) end",
            "o1 c1 true o2 c2 false o3 c3 false"
        },
        {"running", running, "o1 o2 c2 false u1 c1 1"},
        {"normal", normal, "o1 o2 c2 false u1 c1 1"}
    })
end

-- A closure that takes the owner it captures closes it once, where its body
-- raises as well, and where it never runs.
function M.aClosureThatTakesItsCaptureClosesItOnce()
    local holds = "local o = open(1) local run = function(): integer takes (o) return "
    closeOnce({
        {"runs", holds .. "eat(o) end say(run())", "o1 u1 c1 1"},
        {
            "raises",
            "local function go(): any " .. holds .. "early(o) end return run() end say(pcall(go))",
            "o1 c1 false early"
        },
        {"protected", holds .. "early(o) end say(pcall(run))", "o1 c1 false early"},
        {"never", holds .. "eat(o) end say(1)", "o1 1 c1"},
        {
            "raisesBefore",
            "local function go(): any " .. holds .. "eat(o) end local n = fail(\"before\") return n end say(pcall(go))",
            "o1 c1 false before"
        }
    })
end

function M.anOwnerHandedOnByAGenericFunctionClosesOnce()
    closeOnce({
        {"fresh", "say(run(eat, open(1)))", "o1 u1 c1 1"},
        {"named", "local o = open(1) say(run(eat, o))", "o1 u1 c1 1"},
        {"raises", "say(pcall(function(): any return run(early, open(1)) end))", "o1 c1 false early"}
    })
end

-- A generic function cannot close what is in its `...`. Where it raises, or
-- returns, before it hands that on, its caller closes the owners it gave.
function M.anOwnerAGenericFunctionNeverHandsOnClosesOnce()
    local function generic(body, results)
        return "local function both<A..., R...>(b: boolean, scoped f: function(A...): R..., ...: A...): " .. (
            results or "R..."
        ) .. " " .. body .. " end "
    end

    local faulty = "local function both<A..., R...>(t: any, f: function(A...): R..., ...: A...): R..."
        .. " local q = t.x.y return f(...) end "
    local raises = generic("error(\"g\", 0) return f(...)")
    local guarded = generic("if b then error(\"g\", 0) end return f(...)")
    local calls = generic("fail(\"g\") return f(...)")
    local yields = generic("coroutine.yield(\"y\") return f(...)")
    local maybe = "local function both<A...>(b: boolean, f: function(A...): integer, ...: A...): integer"
        .. " if b then local _ = f(...) end return 5 end "
    local outer = "local function outer<A..., R...>(b: boolean, f: function(A...): R..., ...: A...): "
    local pair = "local function pair(takes a: affine(H, close), takes b: affine(H, close)): integer"
        .. " own.drop(a) own.drop(b) return 1 end "

    local function protected(call)
        return "say(pcall(function(): any return " .. call .. " end))"
    end

    closeOnce({
        {"raises", raises .. protected("both(true, eat, open(2))"), "o2 c2 false g"},
        {"guardRaises", guarded .. protected("both(true, eat, open(2))"), "o2 c2 false g"},
        {"guardPasses", guarded .. "say(both(false, eat, open(2)))", "o2 u2 c2 2"},
        {
            "guardInALoop",
            guarded .. "for i = 1, 3 do " .. protected("both(i % 2 == 0, eat, open(i))") .. " end",
            "o1 u1 c1 true 1 o2 c2 false g o3 u3 c3 true 3"
        },
        {"anotherCallRaises", calls .. protected("both(true, eat, open(2))"), "o2 c2 false g"},
        {
            "anArgumentRaises",
            "local function both<A..., R...>(scoped f: function(integer, A...): R..., ...: A...): R..."
            .. " return f(fail(\"g\"), ...) end"
            .. " local function g(n: integer, takes h: affine(H, close)): integer own.drop(h) return n end "
            .. protected(
                "both(g, open(2))"
            ),
            "o2 c2 false g"
        },
        {"twoOwners", calls .. pair .. protected("both(true, pair, open(2), open(3))"), "o2 o3 c3 c2 false g"},
        {
            "named",
            guarded .. "say(pcall(function(): any local p = open(3) return both(true, eat, p) end))",
            "o3 c3 false g"
        },
        {
            "refilled",
            maybe .. "local p = open(1) say(both(false, eat, p)) p = open(2) say(both(true, eat, p))",
            "o1 c1 5 o2 u2 c2 5"
        },
        {"yielded", raises .. protected("both(true, eat, do yield open(2) end)"), "o2 c2 false g"},
        {
            "field",
            raises
            .. "say(pcall(function(): any local c = Case(h = open(4))"
            .. " if c.h ~= nil then both(true, eat, c.h) end return 1 end))",
            "o4 c4 empty false g"
        },
        {"record", raises .. protected("both(true, each, Pair(open(1), open(2)))"), "o1 o2 c2 c1 false g"},
        -- Through two generic functions, each of which may be the one that
        -- raises, and through one that catches the raise.
        {
            "innerRaises",
            raises .. outer .. "R... return both(b, f, ...) end " .. protected("outer(true, eat, open(2))"),
            "o2 c2 false g"
        },
        {
            "outerRaises",
            generic(
                "return f(...)"
            ) .. outer .. "R... fail(\"g\") return both(b, f, ...) end " .. protected("outer(true, eat, open(2))"),
            "o2 c2 false g"
        },
        {
            "innerRaisesLast",
            "local function inner<A..., R...>(f: function(A...): R..., ...: A...): R... fail(\"in\") return f(...) end"
            .. " local function outer<A..., R...>(f: function(A...): R..., ...: A...): R... return inner(f, ...) end "
            .. protected(
                "outer(eat, open(2))"
            ),
            "o2 c2 false in"
        },
        -- A fault is no call, so the function does not come back from it.
        {
            "faults",
            faulty
            .. "say((pcall(function(): any return both({}, eat, open(2)) end)))"
            .. " say(both({x = {y = 1}}, eat, open(3)))"
            .. " say(pcall(function(): any return both({x = {y = 1}}, early, open(4)) end))",
            "o2 c2 false o3 u3 c3 3 o4 c4 false early"
        },
        {
            "faultsWithTwoOwners",
            faulty .. pair .. "say((pcall(function(): any return both({}, pair, open(2), open(3)) end)))",
            "o2 o3 c3 c2 false"
        },
        {
            "innerFaults",
            faulty
            .. "local function outer<A..., R...>(t: any, f: function(A...): R..., ...: A...): R..."
            .. " return both(t, f, ...) end"
            .. " local function later<A..., R...>(t: any, f: function(A...): R..., ...: A...): R..."
            .. " local z = t.x return both(t, f, ...) end"
            .. " say((pcall(function(): any return outer({}, eat, open(2)) end)))"
            .. " say((pcall(function(): any return later({}, eat, open(3)) end)))"
            .. " say(outer({x = {y = 1}}, eat, open(4))) say(later({x = {y = 1}}, eat, open(5)))",
            "o2 c2 false o3 c3 false o4 u4 c4 4 o5 u5 c5 5"
        },
        {
            "faultsOnlyAnswering",
            "local function id<A...>(t: any, ...: A...): A... local q = t.x.y return ... end"
            .. " say((pcall(function(): any local o = id({}, open(2)) return 1 end)))"
            .. " do local o = id({x = {y = 1}}, open(3)) say(use(o)) end",
            "o2 c2 false o3 u3 3 c3"
        },
        {"neverCalled", maybe .. "say(both(false, eat, open(2))) say(both(true, eat, open(3)))", "o2 c2 5 o3 u3 c3 5"},
        {
            "neverCalledInside",
            maybe
            .. "local function outer<A...>(b: boolean, f: function(A...): integer, ...: A...): integer"
            .. " local r = both(b, f, ...) say(\"mid\") return r end"
            .. " say(outer(false, eat, open(2))) say(outer(true, eat, open(3)))",
            "o2 mid c2 5 o3 u3 c3 mid 5"
        },
        -- With a yield before the call, resumed and closed.
        {
            "yieldsThenCalls",
            yields
            .. "local co = coroutine.create(function(): any return both(true, eat, open(2)) end)"
            .. " say(coroutine.resume(co)) say(coroutine.resume(co))",
            "o2 true y u2 c2 true 2"
        },
        {
            "closedWhereItYields",
            yields
            .. "local co = coroutine.create(function(): any return both(true, eat, open(2)) end)"
            .. " say(coroutine.resume(co)) say(coroutine.close(co))",
            "o2 true y c2 true"
        },
        -- Where the function's type does not say that it is generic.
        {
            "typedAsAnother",
            raises
            .. "local g = (both as any) as function(b: boolean, f: function(takes h: affine(H, close)): integer,"
            .. " takes h: affine(H, close)): integer "
            .. protected(
                "g(true, eat, open(2))"
            ) .. " say(pcall(g, true, eat, open(3)))",
            "o2 c2 false g o3 c3 false g"
        }
    })
end

-- A value that is no function takes nothing, and neither does a wrapped
-- coroutine that has finished, read from a field or as a method.
function M.anOwnerGivenToWhatCannotRunClosesOnce()
    local none = "local g = (nil as any) as function(takes h: affine(H, close)): integer "
    local record = "local record Runs w: function(r: Runs, takes h: affine(H, close)): integer end "
        .. "local w = coroutine.wrap(function(r: Runs, takes h: affine(H, close)): integer return eat(h) end)"
        .. " local r = Runs(w = w) say(r:w(open(1))) "
    local noMethod = "local record Runs w: function(r: Runs, takes h: affine(H, close)): integer end "
        .. "local r = ({} as any) as Runs "
    closeOnce({
        {"none", none .. "say((pcall(function(): any return g(open(2)) end)))", "o2 c2 false"},
        {"noneProtected", none .. "say((pcall(g, open(2))))", "o2 c2 false"},
        {"noneHandedOn", none .. "say((pcall(function(): any return run(g, open(2)) end)))", "o2 c2 false"},
        {"method", record .. "say((pcall(function(): any return r:w(open(2)) end)))", "o1 u1 c1 1 o2 c2 false"},
        {"field", record .. "say((pcall(function(): any return r.w(r, open(2)) end)))", "o1 u1 c1 1 o2 c2 false"},
        {"noMethod", noMethod .. "say((pcall(function(): any return r:w(open(2)) end)))", "o2 c2 false"}
    })
end

-- The function that takes an owner closes it where it raises, called directly
-- as well: nothing else holds it then.
function M.aRaiseClosesWhatTheFunctionTook()
    closeOnce({
        {"before", "say(pcall(function(): any return early(open(1)) end))", "o1 c1 false early"},
        {"named", "say(pcall(function(): any local o = open(1) return early(o) end))", "o1 c1 false early"},
        {"after", "say(pcall(function(): any return late(open(1)) end))", "o1 u1 c1 false late"},
        {
            "untaken",
            "local function g(b: boolean, takes h: affine(H, close)): any return b and eat(h) end"
            .. " say(g(false, open(1)), g(true, open(2)))",
            "o1 c1 o2 u2 c2 false 2"
        },
        {"spent", "say(pcall(function(): any return spent(open(1)) end))", "o1 c1 false spent"},
        {"oneOfTwo", "say(pcall(function(): any return two(1, open(1), open(2)) end))", "o1 o2 c1 c2 false two"},
        {"method", "say(pcall(function(): any return Reader(1):early(open(1)) end))", "o1 c1 false method"},
        {
            "optional",
            "local function g(takes h: affine(H, close)?): integer local n = fail(\"g\") own.drop(h) return n end"
            .. " say(pcall(function(): any return g(open(1)) end)) say(pcall(function(): any return g(nil) end))",
            "o1 c1 false g false g"
        },
        {
            "reinitialized",
            "local function g(takes h: affine(H, close)): integer own.drop(h) h = open(2)"
            .. " local n = fail(\"g\") own.drop(h) return n end"
            .. " say(pcall(function(): any return g(open(1)) end))",
            "o1 c1 o2 c2 false g"
        },
        {
            "captured",
            "local function g(takes h: affine(H, close)): integer"
            .. " const k = function(): integer takes (h) return eat(h) end"
            .. " local n = fail(\"g\") return n + k() end"
            .. " say(pcall(function(): any return g(open(1)) end))",
            "o1 c1 false g"
        },
        {
            "released",
            "local function g(takes h: affine(H, close)): integer"
            .. " local raw = @unsafe own.release(h) return raw.id + fail(\"g\") end"
            .. " say(pcall(function(): any return g(open(1)) end))",
            "o1 false g"
        }
    })
end

function M.aFaultDuringAnOperationClosesLiveOwners()
    closeOnce({
        {"index", "local t: any = {} local a = open(1) local b = open(2) local q = t.x.y", "o1 o2 c2 c1 raised"},
        {"arithmetic", "local t: any = {} local a = open(1) local q = t.x + 1", "o1 c1 raised"},
        {"negation", "local t: any = {} local a = open(1) local q = -t.x", "o1 c1 raised"},
        {
            "interpolation",
            "local record T function __tostring(self): string return fail(\"display\") as any end end local t: any = T() "
            .. "local a = open(1) return `value ${t}`",
            "o1 c1 raised"
        },
        {
            "printArguments",
            "local record T function __tostring(self): string return fail(\"display\") as any end end local t: any = T() "
            .. "local record O function __tostring(self): string say(\"later\") return \"text\" end end local other: any = O() "
            .. "local a = open(1) print(t, other)",
            "o1 c1 raised"
        },
        {"modulo", "local zero = yes and 0 or 1 local a = open(1) local q = 1 % zero", "o1 c1 raised"},
        {
            "unsignedDivision",
            "local zero = yes and 0ULL or 1ULL local a = open(1) local q = 1ULL // zero",
            "o1 c1 raised"
        },
        {"write", "local t: any = {} local a = open(1) t.x.y = 2", "o1 c1 raised"},
        {"length", "local t: any = {} local a = open(1) local q = #t.x", "o1 c1 raised"},
        {
            "takingParameter",
            "local t: any = {} local function g(takes a: affine(H, close)): any "
            .. "local q = t.x.y own.drop(a) return q end "
            .. "say((pcall(g, open(1))))",
            "o1 c1 false"
        },
        {
            "indexerRaises",
            "local record T function __index(self, _key: string): integer return fail(\"index\") end end local t: any = T() "
            .. "local function g(): any local a = open(1) return t.x end "
            .. "say(xpcall(g, handler))",
            "o1 h c1 false handled index"
        },
        {
            "handlerRunsBeforeCleanup",
            "local t: any = {} local function g(): any local a = open(1) return t.x.y end "
            .. "say((xpcall(g, handler)))",
            "o1 h c1 false"
        }
    })
end

-- A record whose fields own closes those its taker has not moved out.
function M.aRaiseClosesTheFieldsTheFunctionStillHolds()
    local pair = "local p = Pair(a = open(1), b = open(2)) "
    closeOnce({
        {"each", pair .. "say(each(p))", "o1 o2 c1 c2 1"},
        {"eachProtected", pair .. "say(pcall(each, p))", "o1 o2 c1 c2 true 1"},
        {"first", "say(pcall(function(): any " .. pair .. "return first(p) end))", "o1 o2 c1 c2 false first"},
        {"firstProtected", pair .. "say(pcall(first, p))", "o1 o2 c1 c2 false first"},
        {"closesItself", "local c = Case(h = open(1)) say(pcall(unpacked, c))", "o1 u1 c1 empty false unpacked"}
    })
end

function M.anOwnerGivenToAConstructorClosesOnce()
    closeOnce({
        {"fresh", "local b = Box(open(1), 5) say(b.n)", "o1 5 b5 c1"},
        {"named", "local o = open(1) local b = Box(o, 5) say(b.n)", "o1 5 b5 c1"},
        {"raisesHolding", "say(pcall(function(): any local b = Box(open(1), 0) return b.n end))", "o1 c1 false box"},
        {
            "argumentRaises",
            "say(pcall(function(): any local b = Box(open(1), fail(\"n\")) return b.n end))",
            "o1 c1 false n"
        },
        {"opens", "local b = Opened() say(\"after\")", "o1 built after c1"},
        {"moves", "local b = Moved() say(\"after\")", "o1 built after c1"},
        {
            "raisesWithAFreshOne",
            "say(pcall(function(): any local b = StoresFresh() return 1 end))",
            "o1 c1 false stored"
        },
        {
            "raisesWithMoved",
            "say(pcall(function(): any local b = StoresLocal() return 1 end))",
            "o1 o2 c2 c1 false stored"
        }
    })
end

function M.anOwnerGivenAsAPositionalFieldClosesOnce()
    closeOnce({
        {"fresh", "local p = Pair(open(1), open(2)) say(\"after\")", "o1 o2 after c2 c1"},
        {"yielded", "local p = Pair(open(1), do yield open(2) end) say(\"after\")", "o1 o2 after c2 c1"}
    })
end

-- An owner a `do` or `switch` expression gives is its statement's until what
-- receives it takes it, as one a call gives is.
function M.anOwnerAnExpressionGivesClosesOnce()
    local given = {
        yielded = "do yield open(2) end",
        moved = "do local o = open(2) yield o end",
        onOnePath = "do if yes then yield open(2) end yield open(3) end",
        switched = "switch #log do case 9 -> open(3) else -> open(2) end",
        nested = "do yield switch #log do case 9 -> open(3) else -> open(2) end end"
    }
    local uses = {
        {"lent", "say(use(@)) say(\"after\")", "o2 u2 2 c2 after"},
        {"lentAlone", "use(@) say(\"after\")", "o2 u2 c2 after"},
        {"lentTwice", "say(use(open(1)) + use(@))", "o1 u1 o2 u2 3 c2 c1"},
        {"lentInALoop", "for i = 1, 2 do use(@) end", "o2 u2 c2 o2 u2 c2"},
        {
            "lentAndRaises",
            "local function g(borrows h: H, n: integer): integer return n end"
            .. " say(pcall(function(): any return g(@, fail(\"g\")) end))",
            "o2 c2 false g"
        },
        {"returnedFrom", "local function g(): integer return use(@) end say(g())", "o2 u2 c2 2"},
        {"taken", "say(eat(@))", "o2 u2 c2 2"},
        {"takenProtected", "say(pcall(early, @))", "o2 c2 false early"},
        {
            "takenAndRaises",
            "local function g(takes h: affine(H, close), n: integer): integer own.drop(h) return n end"
            .. " say(pcall(function(): any return g(@, fail(\"g\")) end))",
            "o2 c2 false g"
        },
        {"takenOnOnePath", "say(yes ? eat(@) : 0) say(yes ? 0 : eat(@))", "o2 u2 c2 2 0"},
        {"takenInATest", "if eat(@) == 2 then say(\"after\") end", "o2 u2 c2 after"},
        {"bound", "local o = @ say(use(o))", "o2 u2 2 c2"},
        {"boundAmongOthers", "local o, n = @, 5 say(use(o), n)", "o2 u2 2 5 c2"},
        {"refilled", "local o = open(1) own.drop(o) o = @ say(use(o))", "o1 c1 o2 u2 2 c2"},
        {"refilledAmongOthers", "local o, n = open(1), 0 own.drop(o) o, n = @, 4 say(n)", "o1 c1 o2 4 c2"},
        {"returned", "local function g(): affine(H, close) return @ end say(use(g()))", "o2 u2 2 c2"},
        {"field", "local p = Pair(a = open(1), b = @) say(\"after\")", "o1 o2 after c2 c1"},
        {"constructor", "local b = Box(@, 5) say(b.n)", "o2 5 b5 c2"}
    }
    local cases = {}
    for name, text in pairs(given) do
        for _, use in ipairs(uses) do
            cases[#cases + 1] = {name .. " " .. use[1], (use[2]:gsub("@", text)), use[3]}
        end
    end
    closeOnce(cases)
end

-- A constructor's field holds one owner. A loop or a `goto` that comes back to
-- the store of one would lose the owner stored before.
function M.aConstructorStoresAnOwnerOnce()
    local function built(body, field)
        return "local record D\n    a: affine(H, close)" .. (
            field or ""
        )
            .. "\n    n: integer = 0\n    constructor(self): affine(D, D.fin)\n        "
            .. body
            .. "\n    end\n    function fin(takes self): nil if self.a ~= nil then close(self.a) end end\nend\n"
    end

    local refused = {
        {"for", built("for i = 1, 2 do self.a = open(i) end", "?")},
        {"forRaises", built("for i = 1, 2 do self.a = open(i) end error(\"l\", 0)", "?")},
        {"forIn", built("for i in pairs({1, 2}) do self.a = open(i) end", "?")},
        {"while", built("while use(H(1)) == 1 do self.a = open(1) end", "?")},
        {"repeat", built("local i: integer = 0 repeat i += 1 self.a = open(i) until i >= 2")},
        {"goto", built("local i: integer = 0 ::again:: i += 1 self.a = open(i) if i < 2 then goto again end")},
        {"breaksOnOnePath", built("for i = 1, 3 do self.a = open(i) if use(H(1)) == 2 then break end end", "?")},
        {"continues", built("for i = 1, 3 do if i == 2 then continue end self.a = open(i) end", "?")},
        {"innerBreaks", built("for i = 1, 3 do for j = 1, 3 do self.a = open(j) break end end", "?")},
        {"insideAnExpression", built("for i = 1, 2 do self.n = do self.a = open(i) yield i end end", "?")}
    }
    for _, case in ipairs(refused) do
        local text = PRELUDE .. case[2]
        local tree = parser.parse(text, NAME)
        test.eq(#tree.errors, 0, case[1])
        local found = 0
        for _, problem in ipairs(checker.check(tree, NAME, corechunk.environmentInUse(), {moduleName = "main"})) do
            if (problem.msg or problem.message) == 'assignment overwrites live affine field "a"' then
                test.eq(problem.code, "NUPP2602", case[1])
                found = found + 1
            end
        end
        test.eq(found, 1, case[1])
    end
    local raising = "say(pcall(function(): any local d = D() return 1 end))"
    closeOnce({
        {
            "leavesOnceStored",
            "local record D a: affine(H, close)? constructor(self): affine(D, D.fin)"
            .. " for i = 1, 5 do if i == 2 then self.a = open(i) break end end end"
            .. " function fin(takes self): nil if self.a ~= nil then close(self.a) end end end"
            .. " local d = D() say(\"after\")",
            "o2 after c2"
        },
        {
            "leavesOnceStoredThenRaises",
            "local record D a: affine(H, close)? constructor(self): affine(D, D.fin)"
            .. " while true do self.a = open(1) break end fail(\"x\") end"
            .. " function fin(takes self): nil if self.a ~= nil then close(self.a) end end end "
            .. raising,
            "o1 c1 false x"
        },
        {
            "jumpsPast",
            "local record D a: affine(H, close) constructor(self): affine(D, D.fin)"
            .. " local i: integer = 0 ::again:: i += 1 if i < 3 then goto again end self.a = open(i) end"
            .. " function fin(takes self): nil close(self.a) end end"
            .. " local d = D() say(\"after\")",
            "o3 after c3"
        }
    })
end

-- An error from what a generic function ends by calling passes it by, though one
-- raised before that has to stop there: it holds nothing any more.
function M.anErrorPassesAGenericFunctionThatHandedOn()
    local both = "local function both<A..., R...>(n: integer, f: function(A...): R..., ...: A...): R..."
        .. " if n < 0 then fail(\"g\") end return f(...) end "
    local bad = "local function bad(n: integer): integer if n > 0 then fail(\"bad\") end return 4 end "
    local at = "local function at(n: integer): integer error(\"at\", n) return 1 end "
    closeOnce({
        {"raises", both .. bad .. "say(pcall(function(): any local r = both(1, bad, 3) return r end))", "false bad"},
        {"uncaught", both .. bad .. "both(1, bad, 3) say(\"after\")", " raised"},
        {"answers", both .. bad .. "say(both(1, bad, 0))", "4"},
        {
            "handled",
            both
            .. bad
            .. "say(xpcall(function(): any local r = both(1, bad, 3) say(\"after\") return r end, handler))",
            "h false handled bad"
        },
        {
            "holding",
            both
            .. bad
            .. "say(pcall(function(): any local o = open(9) local r = both(1, bad, 3) say(\"after\") return r end))",
            "o9 c9 false bad"
        },
        -- Such a call is a tail call: level 2 is the function around it.
        {
            "positioned",
            both
            .. at
            .. "local _, one = pcall(function(): any local r = both(1, at, 1) return r end)"
            .. " local _, two = pcall(function(): any\nlocal r = both(1, at, 2)\nreturn r end)"
            .. " local a, b = tostring(one):match(\":(%d+):\"), tostring(two):match(\":(%d+):\")"
            .. " say((tonumber(b) or 0) - (tonumber(a) or 0))",
            "1"
        },
        {
            "overflows",
            both
            .. "local function deep(n: integer): integer if n == 0 then return 7 end return both(1, deep, n - 1) end"
            .. " local ok, why = pcall(deep, 1000000)"
            .. " say(ok, tostring(why):match(\"stack overflow\")) say(deep(50))",
            "false stack overflow 7"
        },
        {
            "closed",
            both
            .. "local co = coroutine.create(function(): any local o = open(1)"
            .. " local r = both(1, coroutine.yield as any, 6) say(\"after\") return r end)"
            .. " say(coroutine.resume(co)) say(coroutine.close(co)) say(coroutine.status(co))",
            "o1 true 6 c1 true dead"
        },
        -- One that runs nothing that can raise before it hands on holds nothing.
        {
            "quietBefore",
            "local n: integer = 0 local function between<A...>(f: function(A...): integer, ...: A...): integer"
            .. " local k = n * 2 n = n + 1 local r = f(...) n = n + k return r end"
            .. " say(between(eat, open(1))) say((pcall(function(): any return between(early, open(2)) end)))"
            .. " say((pcall(function(): any return between((nil as any) as function(takes h: affine(H, close)): integer,"
            .. " open(3)) end)))",
            "o1 u1 c1 1 o2 c2 false o3 c3 false"
        },
        {
            "protects",
            "local function caught<A...>(f: function(A...): integer, ...: A...): integer"
            .. " local ok = pcall(f, ...) return ok and 1 or 0 end"
            .. " say(caught(eat, open(1))) say(caught(early, open(2)))"
            .. " say(caught((nil as any) as function(takes h: affine(H, close)): integer, open(3)))",
            "o1 u1 c1 1 o2 c2 0 o3 c3 0"
        },
        {
            "asserts",
            "local function sure<A...>(...: A...): A... return assert(...) end"
            .. " say((pcall(function(): any local a, b = sure(false, open(1)) return 1 end)))"
            .. " do local a, b = sure(true, open(2)) say(\"mid\") end",
            "o1 c1 false o2 mid c2"
        },
        -- What it called first may be such a function too, before a fault.
        {
            "faultsAfterAnother",
            both
            .. "local function faulty<A..., R...>(t: any, f: function(A...): R..., ...: A...): R..."
            .. " local w = both(1, eat, open(7)) local q = t.x.y return f(...) end"
            .. " say((pcall(function(): any return faulty({}, eat, open(2)) end)))",
            "o2 o7 u7 c7 c2 false"
        }
    })
end

-- Nothing says what an untyped function does with an owner a call hands it, or
-- an untyped coroutine with one it is resumed with.
function M.anOwnerIsNotHandedOnUntyped()
    local cases = {
        {"local g: any = eat pcall(g, open(1))", "a live capability cannot cross an untyped call"},
        {
            "local g: any = eat local o = open(1) xpcall(g, handler, o)",
            "a live capability cannot cross an untyped call"
        },
        {"local g: any = eat run(g, open(1))", "a live capability cannot cross an untyped call"},
        {
            "local co = coroutine.create(function(): any return coroutine.yield() end) coroutine.resume(co)"
            .. " coroutine.resume(co, open(1))",
            "a live capability cannot cross an untyped resume"
        }
    }
    for _, case in ipairs(cases) do
        local text = PRELUDE .. case[1] .. "\n"
        local tree = parser.parse(text, NAME)
        test.eq(#tree.errors, 0, case[1])
        local found = nil
        for _, problem in ipairs(checker.check(tree, NAME, corechunk.environmentInUse(), {moduleName = "main"})) do
            if problem.code == "NUPP2611" then
                found = problem.msg or problem.message
            end
        end
        assert(found and found:find(case[2], 1, true), case[1] .. ": " .. tostring(found))
    end
end

return M
