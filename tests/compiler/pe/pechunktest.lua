-- Runtime `load` chunks through the partial evaluator: a chunk is plain Lua,
-- the body of a function of `...` whose free names are fields of its
-- environment, or a checked Nupp module compiled as a module instance
-- (`nupp.compiler.vm.corechunk`). Each fixture runs to what Lua answers for
-- it, or, for a Nupp fragment, what its source says.
local test = require("assert")
local corechunk = require("nupp.compiler.vm.corechunk")
local program = require("nupp.compiler.vm.programgraph")
local route = require("nupp.compiler.pe.route")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local writer = require("nupp.compiler.vm.coreartifact")
local M = {}

local cases = dofile(require("tests.helpers.paths").tests .. "/compiler/pe/differentialcases.lua")
local CHUNKS, MODULES, ran, moduleRan = cases.CHUNKS, cases.MODULES, cases.ran, cases.moduleRan

-- Each chunk runs to its recorded answer.
function M.chunksRunToTheirRecordedAnswers()
    local differing = {}
    for _, case in ipairs(CHUNKS) do
        local answer = ran(case)
        if answer ~= case.expected then
            differing[#differing + 1] = case.name .. ": " .. answer .. " for " .. case.expected
        end
    end
    test.eq(#differing, 0, table.concat(differing, "\n"))
end

-- A `goto` past the declaration of an owner to a label its block goes on from,
-- with the owner still held, is refused where the owner is declared. What
-- never runs is refused too: evaluation proves it of the last three, and the
-- source alone decides.
function M.aGotoPastAnOwnersDeclarationIsRefused()
    local bodies = {
        plain = "if a then goto past end local owner = open(1) ::past:: print(1)",
        dropped = "if a then goto past end local owner = open(1) own.drop(owner) ::past:: print(1)",
        repeated = "repeat if a then goto past end local owner = open(1) ::past:: print(1) until true",
        returned = "if true then return 2 end if a then goto past end local owner = open(1) ::past:: print(1)",
        looped = "if a then goto past end while true do return 2 end local owner = open(1) ::past:: print(1)",
        folded = "local n = 1 if a and n > 16 then goto past end local owner = open(1) ::past:: print(1)"
    }
    for name, body in pairs(bodies) do
        local text = [[
local record R
    id: integer
end
local function close(takes r: R): nil
end
local function open(id: integer): affine(R, close)
    return R(id = id)
end
local function passes(a: any): integer
do ]]
            .. body
            .. [[ end
    return 1
end
return passes(nil)
]]
        local catalog = assert(corechunk.describeModule(text, "pechunk-goto.nupp", "@pechunk-goto.nupp", "pechunkgoto"))
        local column = assert(("do " .. body):find("local owner", 1, true))
        local profile = route.profile()
        local seen = 0
        for _, owner in ipairs(catalog.owners) do
            if owner.kind == "function" and owner.name == "passes" then
                seen = seen + 1
                local built, problem = pcall(program.ownerGraph, catalog, owner, profile)
                test.eq(built, false, name)
                test.eq(
                    problem,
                    "cannot compile function `passes`: unsupported goto past an owner's declaration at pechunk-goto.nupp:10:"
                    .. column,
                    name
                )
            end
        end
        test.eq(seen, 1, name)
    end
end

-- A `continue` written in an operand of a `repeat` body that then declares an
-- owner leaves before the owner is made.
function M.aContinueInAnOperandBeforeAnOwnerRuns()
    local case = {
        name = "operandContinue",
        prelude = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    log[#log + 1] = "o" .. id
    return R(id = id)
end
]],
        text = [[
local function f(a: any): string
    log = {}
    repeat
        local sum = 1 + (do
            if a then
                continue
            end
            yield 1
        end)
        local owner = open(sum)
    until true
    return table.concat(log, " ")
end
return f(true), f(nil)
]]
    }
    test.eq(moduleRan(case), "string: string:o2 c2")
end

-- What the bodies below open, close and tell.
local TELLING = [[
local log: {string} = {}
local record R
    id: integer
end
local function close(takes r: R): nil
    log[#log + 1] = "c" .. r.id
end
local function open(id: integer): affine(R, close)
    log[#log + 1] = "o" .. id
    return R(id = id)
end
local function tell(value: any): any
    log[#log + 1] = tostring(value)
    return value
end
]]

-- A `goto` to the label ending a loop's body continues that loop: past the
-- declaration of an owner, which the paths that made it close after a
-- `repeat`'s test; from an expression; from a loop inside it or that loop's
-- test; and where an outer block's label has the same name.
function M.aGotoToTheEndOfALoopContinuesIt()
    local cases = {
        {
            name = "pastAnOwner",
            body = [[
    local n: integer = 0
    repeat
        n += 1
        local first = open(n)
        if a and n == 2 then
            goto next
        end
        local second = open(10 * n)
        ::next::
    until tell(first.id) == 3
]],
            expected = "o1 o10 1 c10 c1 o2 2 c2 o3 o30 3 c30 c3 | o1 o10 1 c10 c1 o2 o20 2 c20 c2 o3 o30 3 c30 c3"
        },
        {
            name = "fromASwitch",
            body = [[
    local n: integer = 0
    repeat
        n += 1
        local value: integer = switch n do
            case 2 -> do
                goto next
            end
            else -> n * 10
        end
        tell(value)
        ::next::
    until n == 3
]],
            expected = "10 30 | 10 30"
        },
        {
            name = "outOfAnInnerLoop",
            body = [[
    local n: integer = 0
    repeat
        n += 1
        local outer = open(n)
        for i = 1, 2 do
            local inner = open(10 * n + i)
            local value = 1 + (do
                if a and i == 1 then
                    goto next
                end
                yield i
            end)
            tell(value)
        end
        local last = open(100 + n)
        ::next::
    until tell(outer.id) == 2
]],
            expected = "o1 o11 c11 1 c1 o2 o21 c21 2 c2"
            .. " | o1 o11 2 c11 o12 3 c12 o101 1 c101 c1 o2 o21 2 c21 o22 3 c22 o102 2 c102 c2"
        },
        {
            name = "outOfAnInnerTest",
            body = [[
    for n = 1, 2 do
        local m: integer = 0
        while (do
            if a and m == 1 then
                goto next
            end
            yield m < 2
        end) do
            m += 1
            tell(m)
        end
        tell("end")
        ::next::
    end
]],
            expected = "1 1 | 1 2 end 1 2 end"
        },
        {
            -- Known arguments: the call is computed as the program is built.
            name = "inACallThatComputes",
            body = [[
    local function search(limit: integer): integer
        local found: integer = 0
        for i = 1, limit do
            for j = 1, limit do
                if j > i then
                    goto next
                end
                found += i * j
            end
            found += 100
            ::next::
        end
        return found
    end
    tell(search(3))
]],
            expected = "125 | 125"
        },
        {
            name = "toOneOfTheLabelsThatEndIt",
            body = [[
    for n = 1, 2 do
        if a then
            goto one
        end
        local owner = open(n)
        ::one::;
        ::two::
    end
]],
            expected = " | o1 c1 o2 c2"
        },
        {
            name = "ofOneName",
            body = [[
    for i = 1, 2 do
        do
            if i == 1 then
                goto next
            end
            tell("a")
            ::next::
            tell("b")
        end
        if a then
            goto next
        end
        tell("c")
        ::next::
    end
]],
            expected = "b a b | b c a b c"
        }
    }
    for _, case in ipairs(cases) do
        local answer = moduleRan({
            name = case.name,
            prelude = TELLING,
            text = "local function f(a: any): string\n    log = {}\n"
            .. case.body
            .. "    return table.concat(log, \" \")\nend\nreturn f(true) .. \" | \" .. f(nil)\n"
        })
        test.eq(answer, "string:" .. case.expected, case.name)
    end
end

-- A `goto` whose label is in an inner block goes there, whatever the loop around
-- it ends in: past the declaration of an owner that block closes, out of an
-- expression, and back to a label already passed. Each body runs as it is,
-- where the loop's label has the same name, and with another name there.
function M.aGotoToAnInnerLabelIsNeverTheOuterOne()
    local cases = {
        {
            name = "pastAnOwner",
            body = "for i = 1, 2 do do if a then goto c end local o = open(i) ::c:: end tell(i) ::OUT:: end",
            expected = "1 2 | o1 c1 1 o2 c2 2"
        },
        {
            name = "outOfAnExpression",
            body = "for i = 1, 2 do do local v = 1 + (do if a then goto c end yield i end) tell(v) ::c:: tell(i) end"
            .. " tell(0) ::OUT:: end",
            expected = "1 0 2 0 | 2 1 0 3 2 0"
        },
        {
            name = "outOfASwitch",
            body = "for i = 1, 2 do do local v = switch i do case 1 -> do goto c end else -> i end tell(v) ::c:: tell(0) end"
            .. " ::OUT:: end",
            expected = "0 2 0 | 0 2 0"
        },
        {
            name = "backward",
            body = "for i = 1, 2 do local k: integer = 0 do ::c:: k += 1 if k < 4 then goto c end end tell(k) ::OUT:: end",
            expected = "4 4 | 4 4"
        }
    }
    for _, case in ipairs(cases) do
        for _, out in ipairs({"c", "out"}) do
            local answer = moduleRan({
                name = case.name,
                prelude = TELLING,
                text = "local function f(a: any): string\n    log = {}\n" .. case.body:gsub(
                    "OUT",
                    out
                ) .. "\n    return table.concat(log, \" \")\nend\nreturn f(true) .. \" | \" .. f(nil)\n"
            })
            test.eq(answer, "string:" .. case.expected, case.name .. " " .. out)
        end
    end
end

-- A `goto` back to a label repeats the statements from it to the end of its
-- block, each time with names of their own, and closing what they own. A
-- `break`, `continue`, `return` or `yield` among them is still of what is
-- written around it.
function M.aGotoBackRepeatsTheStatementsFromItsLabel()
    local cases = {
        {
            name = "closesWhatItOwns",
            body = "local k: integer = 0 ::top:: k += 1 local o = open(k) if k < 3 then goto top end tell(o.id)",
            expected = "o1 c1 o2 c2 o3 3 c3"
        },
        {
            name = "keepsWhatIsAroundIt",
            body = "local o = open(7) local k: integer = 0 ::top:: k += 1 tell(o.id) if k < 2 then goto top end tell(k)",
            expected = "o7 7 7 2 c7"
        },
        {
            name = "break",
            body = "for i = 1, 3 do local k: integer = 0 ::top:: k += 1 if k < 2 then goto top end"
            .. " if i == 2 then break end tell(i) end",
            expected = "1"
        },
        {
            name = "continue",
            body = "for i = 1, 3 do local k: integer = 0 ::top:: k += 1 if k < 2 then goto top end"
            .. " if i == 2 then continue end tell(i) end",
            expected = "1 3"
        },
        {
            name = "breakInATest",
            body = "for i = 1, 3 do local k: integer = 0 ::top:: k += 1"
            .. " while (do if i == 2 then break end yield false end) do end if k < 2 then goto top end tell(i) end",
            expected = "1"
        },
        {
            name = "continueOuter",
            body = "for i = 1, 2 do for j = 1, 2 do local k: integer = 0 ::top:: k += 1 if k < 2 then goto top end"
            .. " if j == 2 then goto next end tell(10 * i + j) end ::next:: end",
            expected = "11 21"
        },
        {
            name = "fromAnInnerLoop",
            body = "local k: integer = 0 ::top:: k += 1"
            .. " for j = 1, 3 do if j == 2 and k < 3 then goto top end tell(10 * k + j) end",
            expected = "11 21 31 32 33"
        },
        {
            name = "nested",
            body = "local i: integer = 0 ::a:: i += 1 local j: integer = 0 ::b:: j += 1 tell(10 * i + j)"
            .. " if j < 2 then goto b end if i < 2 then goto a end",
            expected = "11 12 21 22"
        },
        {
            name = "yield",
            body = "tell(do local k: integer = 0 ::top:: k += 1 if k == 3 then yield 30 end if k < 9 then goto top end yield k end)",
            expected = "30"
        },
        {
            name = "closure",
            body = "local gs = {} local k: integer = 0 ::top:: k += 1 local x = k gs[k] = function(): integer return x end"
            .. " if k < 3 then goto top end tell(gs[1]()) tell(gs[2]()) tell(gs[3]())",
            expected = "1 2 3"
        },
        {
            name = "inARepeat",
            body = "local n: integer = 0 repeat n += 1 local k: integer = 0 ::top:: k += 1 if n == 2 then continue end"
            .. " if k < 2 then goto top end tell(n) until n == 3",
            expected = "1 3"
        },
        {
            name = "skipped",
            body = "for i = 1, 2 do local k: integer = 0 if i == 1 then goto done end ::top:: k += 1"
            .. " if k < 4 then goto top end ::done:: tell(k) end",
            expected = "0 4"
        },
        {
            name = "leftForALaterLabel",
            body = "local k: integer = 0 do ::top:: k += 1 tell(k) tell(k) tell(k) if k == 2 then goto done end"
            .. " if k < 9 then goto top end tell(0) ::done:: end tell(k)",
            expected = "1 1 1 2 2 2 2"
        },
        {
            name = "crossed",
            body = "local k: integer = 0 ::a:: k += 1 ::b:: k += 1 tell(k) if k == 2 then goto a end"
            .. " if k == 4 then goto b end tell(0)",
            expected = "2 4 5 0"
        },
        {
            name = "throughAForwardOne",
            body = "local k: integer = 0 ::top:: k += 1 if k == 5 then goto done end if k < 9 then goto top end tell(0)"
            .. " ::done:: tell(k)",
            expected = "5"
        }
    }
    for _, case in ipairs(cases) do
        local answer = moduleRan({
            name = case.name,
            prelude = TELLING,
            text = "local function f(): string\n    log = {}\n    do "
            .. case.body
            .. " end\n    return table.concat(log, \" \")\nend\nreturn f()\n"
        })
        test.eq(answer, "string:" .. case.expected, case.name)
    end
    local top = moduleRan({
        name = "topLevel",
        prelude = TELLING,
        text = "local k: integer = 0\n::top::\nk += 1\ntell(k)\nif k < 3 then goto top end\nreturn table.concat(log, \" \")\n"
    })
    test.eq(top, "string:1 2 3", "topLevel")
end

-- The statements a `goto` repeats are a block of their own, so a `goto` into
-- them from before their label, and an `until` that reads a name they declare,
-- are refused where they are written.
function M.whatAGotoRepeatsIsABlockOfItsOwn()
    local cases = {
        {
            name = "into",
            body = "local k: integer = 0 if a then goto mid end ::top:: k += 1 ::mid:: if k < 3 then goto top end tell(k)",
            at = "goto mid",
            why = "goto into statements another goto repeats"
        },
        {
            name = "until",
            body = "repeat local k: integer = 0 ::top:: k += 1 local t = k if k < 2 then goto top end until t == 2",
            at = "t == 2",
            why = "`until` that reads a local declared in statements a goto repeats"
        }
    }
    for _, case in ipairs(cases) do
        local text = TELLING .. "local function f(a: any): nil\n" .. case.body .. "\nend\nf(true)\n"
        local catalog = assert(
            corechunk.describeModule(text, "pechunk-label.nupp", "@pechunk-label.nupp", "pechunklabel")
        )
        local _, above = (TELLING .. "\n"):gsub("\n", "")
        local place = ("pechunk-label.nupp:%d:%d"):format(above + 1, assert(case.body:find(case.at, 1, true)))
        local built, problem = pcall(program.compile, catalog, route.profile())
        test.eq(built, false, case.name)
        test.eq(problem, "cannot compile function `f`: unsupported " .. case.why .. " at " .. place, case.name)
    end
end

-- A module instance answers what its fragment says.
function M.moduleInstancesRunToTheirRecordedAnswers()
    local differing = {}
    for _, case in ipairs(MODULES) do
        local answer = moduleRan(case)
        if answer ~= case.expected then
            differing[#differing + 1] = case.name .. ": " .. answer .. " for " .. case.expected
        end
    end
    test.eq(#differing, 0, table.concat(differing, "\n"))
end

-- Code at a module's top level that calls a foreign function, by its shape, and
-- what it adds to `out`. Nothing holds the function as a value, so a loop that
-- asks whether it can run at build time must not read one.
local FOREIGN = {
    {"a numeric for", "for i = 1, 2 do add(abs(-i)) end", "1 2"},
    {"a for that never runs", "for i = 1, 0 do add(abs(-i)) end add(abs(-7))", "7"},
    {"a step", "for i = 3, 1, -2 do add(abs(-i)) end", "3 1"},
    {"a limit it gives", "for i = 1, abs(-2) do add(i) end", "1 2"},
    {"nested loops", "for i = 1, 2 do for j = 1, 2 do add(abs(-i * 10 - j)) end end", "11 12 21 22"},
    {"an if in a loop", "for i = 1, 3 do if i == 2 then add(abs(-i)) end end", "2"},
    {"after a continue", "for i = 1, 3 do if i == 2 then continue end add(abs(-i)) end", "1 3"},
    {"after a break", "for i = 1, 3 do if i == 2 then break end add(abs(-i)) end", "1"},
    {"after an if", "if #out > 0 then add(0) end for i = 1, 2 do add(abs(-i)) end", "1 2"},
    {"first in an arm", "if #out > 0 then add(abs(-9)) end for i = 1, 2 do add(abs(-i)) end add(abs(-5))", "1 2 5"},
    {
        "a goto past a loop",
        "do if #out > 0 then goto done end for i = 1, 2 do add(abs(-i)) end ::done:: end add(abs(-3))",
        "1 2 3"
    },
    {"a goto out of a loop", "do for i = 1, 3 do add(abs(-i)) if i == 2 then goto done end end ::done:: end", "1 2"},
    {"a while", "local n = 0 while n < 2 do n = n + 1 add(abs(-n)) end", "1 2"},
    {"a repeat", "local n = 0 repeat n = n + 1 for i = 1, 2 do add(abs(-n * 10 - i)) end until n == 2", "11 12 21 22"},
    {"a generic for", "for _, v in ipairs({-4, -5}) do for i = 1, 1 do add(abs(v as int32)) end end", "4 5"},
    {"a closure", "for i = 1, 2 do local f: function(): any = function(): any return abs(-i) end add(f()) end", "1 2"},
    {
        "a loop in a closure",
        "local f: function(): nil = function(): nil for i = 1, 2 do add(abs(-i)) end end f()",
        "1 2"
    },
    {"a loop in a function", "local function f(): nil for i = 1, 2 do add(abs(-i)) end end f()", "1 2"},
    {"two functions", "for i = 1, 2 do add(abs(-i)) add(toupper(96 + i)) end", "1 65 2 66"},
    {"a loop that leaves the module", "if abs(-1) == 1 then for i = 1, 2 do add(abs(-i)) end end", "1 2"}
}

function M.aForeignFunctionIsCalledFromEveryShapeOfTopLevelCode()
    local differing = {}

    local function check(name, text, expected)
        local answer = moduleRan({
            name = "foreignShapes",
            prelude = [[
cdef function abs(n: int32): int32
cdef function toupper(n: int32): int32
local out: {string} = {}
local function add(value: any): nil
    out[#out + 1] = tostring(value)
end
]]
            .. text
            .. "\n",
            text = "return table.concat(out, \" \")"
        })
        if answer ~= "string:" .. expected then
            differing[#differing + 1] = name .. ": " .. answer .. " for " .. expected
        end
    end

    for _, shape in ipairs(FOREIGN) do
        check(shape[1], shape[2], shape[3])
        -- The same past an error the module might have raised.
        check(shape[1] .. ", after an error", "if #out > 0 then error(\"unreached\") end\n" .. shape[2], shape[3])
    end
    test.eq(#differing, 0, table.concat(differing, "\n"))
end

-- A script's `...` is the command's arguments, which its initializer reads
-- from the copy its opening makes.
function M.aScriptReadsItsArguments()
    local text = [[
local first, second = ...
local all = {...}
local count = select("#", ...)
local last = first
for _, value in ipairs({...}) do
    last = value
end
return tostring(first) .. tostring(second) .. #all .. count .. tostring(last) .. tostring((...))
]]

    local function answer(profile, given)
        local catalog = assert(
            corechunk.describeModule(text, "pechunk-script.nupp", "@pechunk-script.nupp", "pechunkscript", true)
        )
        local compiled = program.compile(catalog, profile)
        local chunk = writer.chunk(executable.fromChecked(compiled, 8, true))
        local held = rawget(_G, "arg")
        rawset(_G, "arg", given)
        local ok, value = pcall(function()
            return assert(load(chunk, "@pechunk-script.nupp", "b"))
        end)
        rawset(_G, "arg", held)
        assert(ok, value)

        return value
    end

    for expected, given in pairs({ab33ca = {"a", "b", "c"}, nilnil00nilnil = {}}) do
        test.eq(answer(route.profile(), given), expected)
    end
end

-- hotreloadtest / sessionReportsStructuralChangesAsRestartRequired and
-- cliWatchCommitsAndKeepsTheLastGoodGeneration: a watched chunk's top
-- level is another once it declares another binding or gives one another
-- value, though nothing reads the binding and a lowering leaves no
-- instruction for it; and it is the same one where only a function's body
-- changed or a local nothing reads was renamed.
function M.aTopLevelDeclarationChangesTheWatchedChunk()
    local function top(text)
        local compiled, problem = corechunk.compileWatched(text, "pechunkwatched.nupp", nil, "pechunkwatched")
        assert(compiled, problem)
        for _, fn in ipairs(compiled.manifest.functions) do
            if fn.chunk then
                return fn.implementation
            end
        end
        error("the watched chunk has no top level")
    end

    local before = "local function value(): integer return 1 end\nreturn value"
    local base = top(before)
    test.eq(top("local function value(): integer return 2 end\nreturn value"), base, "a body changed")
    local added = top("local added: integer = 2\n" .. before)
    assert(added ~= base, "a declaration nothing reads was added")
    assert(top("local added: integer = 3\n" .. before) ~= added, "the value of a local nothing reads was edited")
    test.eq(top("local other: integer = 2\n" .. before), added, "a local nothing reads was renamed")
    test.eq(top("-- about it\nlocal  added: integer = 2\n" .. before), added, "a comment was added")

    -- A value reached through another local nothing reads, and one assigned.
    local chained = top("local a = 1\nlocal b = a + 1\n" .. before)
    assert(top("local a = 4\nlocal b = a + 1\n" .. before) ~= chained, "a value another local is made from was edited")
    test.eq(top("local c = 1\nlocal d = c + 1\n" .. before), chained, "two locals nothing reads were renamed")
    local assigned = top("local a = 1\na = 2\n" .. before)
    assert(top("local a = 1\na = 3\n" .. before) ~= assigned, "a value assigned to a local nothing reads was edited")
    test.eq(top("local c = 1\nc = 2\n" .. before), assigned, "an assigned local was renamed")

    -- A function an unread local holds is that function's change alone.
    local holds = top("local f: function(): integer = function(): integer return 1 end\n" .. before)
    test.eq(
        top("local f: function(): integer = function(): integer return 5 end\n" .. before),
        holds,
        "a held function's body changed"
    )
end

-- A reload publishes a body only when its implementation changed, so that holds all the
-- body does, and not where it is written. base-passes: the manifest already held this;
-- the case records it for the evidence page
function M.aWatchedBodysImplementationHoldsWhatItDoes()
    local function body(text)
        local whole = "local function one(x: any): any return x end\nlocal function two(x: any): any return x end\n"
            .. "local function value(x: any): any\n    "
            .. text
            .. "\nend\nreturn {one, two, value}"
        local compiled, problem = corechunk.compileWatched(whole, "pechunkbody.nupp", nil, "pechunkbody")
        assert(compiled, problem)
        for _, fn in ipairs(compiled.manifest.functions) do
            if fn.name == "value" then
                return fn.implementation
            end
        end
        error("the watched chunk has no function value")
    end

    for _, pair in ipairs({
        {"return one(x)", "return two(x)"},
        {"return require(\"a.b\")", "return require(\"a.c\")"},
        {"return 1", "return 1.0"},
        {"return 0.0", "return -0.0"},
        {"return one(x)", "one(x) return nil"},
        {"return x.left", "return x.right"},
        {"return function() return 1 end", "return one"}
    }) do
        assert(body(pair[1]) ~= body(pair[2]), pair[1] .. " beside " .. pair[2])
    end
    test.eq(body("return one(x)"), body("-- moved\n\n    return one(x)"), "a moved body is the same")
end

-- A chunk's inventory names what keeps it from compiling: nothing, for
-- these.
function M.inventoriesAreEmpty()
    for _, case in ipairs(CHUNKS) do
        local found, problem = corechunk.inventory(case.text, case.name)
        assert(found, problem)
        test.eq(#found.owners, 0, case.name .. ": " .. tostring(found.owners[1] and found.owners[1].problem))
    end
end

return M
