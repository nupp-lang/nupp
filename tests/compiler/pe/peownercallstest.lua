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
        {"lent", "local o = open(1) say(pcall(use, o)) say('after')", "o1 u1 true 1 after c1"},
        {"argumentRaises", "say(pcall(function(): any return pcall(eat, open(fail('id'))) end))", "false id"}
    })
end

function M.anOwnerGivenToACoroutineClosesOnce()
    local co = "local co = coroutine.create(eat) "
    closeOnce({
        {"fresh", co .. "say(coroutine.resume(co, open(1)))", "o1 u1 c1 true 1"},
        {"named", co .. "local o = open(1) say(coroutine.resume(co, o))", "o1 u1 c1 true 1"},
        {"raises", "local co = coroutine.create(early) say(coroutine.resume(co, open(1)))", "o1 c1 false early"},
        {"dead", co .. "coroutine.close(co) coroutine.resume(co, open(1)) say('after')", "o1 c1 after"},
        {
            "deadNamed",
            co .. "coroutine.close(co) local o = open(1) coroutine.resume(co, o) say('after')",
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
        {"named", dead .. "local o = open(2) say(pcall(w, o)) say('after')", "o1 c1 o2 false " .. why .. " after c2"},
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
            "local function go(): any " .. holds .. "eat(o) end local n = fail('before') return n end say(pcall(go))",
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
            "local function g(takes h: affine(H, close)?): integer local n = fail('g') own.drop(h) return n end"
            .. " say(pcall(function(): any return g(open(1)) end)) say(pcall(function(): any return g(nil) end))",
            "o1 c1 false g false g"
        },
        {
            "reinitialized",
            "local function g(takes h: affine(H, close)): integer own.drop(h) h = open(2)"
            .. " local n = fail('g') own.drop(h) return n end"
            .. " say(pcall(function(): any return g(open(1)) end))",
            "o1 c1 o2 c2 false g"
        },
        {
            "captured",
            "local function g(takes h: affine(H, close)): integer"
            .. " const k = function(): integer takes (h) return eat(h) end"
            .. " local n = fail('g') return n + k() end"
            .. " say(pcall(function(): any return g(open(1)) end))",
            "o1 c1 false g"
        },
        {
            "released",
            "local function g(takes h: affine(H, close)): integer"
            .. " local raw = @unsafe own.release(h) return raw.id + fail('g') end"
            .. " say(pcall(function(): any return g(open(1)) end))",
            "o1 false g"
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
            "say(pcall(function(): any local b = Box(open(1), fail('n')) return b.n end))",
            "o1 c1 false n"
        },
        {"opens", "local b = Opened() say('after')", "o1 built after c1"},
        {"moves", "local b = Moved() say('after')", "o1 built after c1"},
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
        {"fresh", "local p = Pair(open(1), open(2)) say('after')", "o1 o2 after c2 c1"},
        {"yielded", "local p = Pair(open(1), do yield open(2) end) say('after')", "o1 o2 after c2 c1"}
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
        {"lent", "say(use(@)) say('after')", "o2 u2 2 c2 after"},
        {"lentAlone", "use(@) say('after')", "o2 u2 c2 after"},
        {"lentTwice", "say(use(open(1)) + use(@))", "o1 u1 o2 u2 3 c2 c1"},
        {"lentInALoop", "for i = 1, 2 do use(@) end", "o2 u2 c2 o2 u2 c2"},
        {
            "lentAndRaises",
            "local function g(borrows h: H, n: integer): integer return n end"
            .. " say(pcall(function(): any return g(@, fail('g')) end))",
            "o2 c2 false g"
        },
        {"returnedFrom", "local function g(): integer return use(@) end say(g())", "o2 u2 c2 2"},
        {"taken", "say(eat(@))", "o2 u2 c2 2"},
        {"takenProtected", "say(pcall(early, @))", "o2 c2 false early"},
        {
            "takenAndRaises",
            "local function g(takes h: affine(H, close), n: integer): integer own.drop(h) return n end"
            .. " say(pcall(function(): any return g(@, fail('g')) end))",
            "o2 c2 false g"
        },
        {"takenOnOnePath", "say(yes ? eat(@) : 0) say(yes ? 0 : eat(@))", "o2 u2 c2 2 0"},
        {"takenInATest", "if eat(@) == 2 then say('after') end", "o2 u2 c2 after"},
        {"bound", "local o = @ say(use(o))", "o2 u2 2 c2"},
        {"boundAmongOthers", "local o, n = @, 5 say(use(o), n)", "o2 u2 2 5 c2"},
        {"refilled", "local o = open(1) own.drop(o) o = @ say(use(o))", "o1 c1 o2 u2 2 c2"},
        {"refilledAmongOthers", "local o, n = open(1), 0 own.drop(o) o, n = @, 4 say(n)", "o1 c1 o2 4 c2"},
        {"returned", "local function g(): affine(H, close) return @ end say(use(g()))", "o2 u2 2 c2"},
        {"field", "local p = Pair(a = open(1), b = @) say('after')", "o1 o2 after c2 c1"},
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
