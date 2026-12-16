-- Runtime `load` chunks through the partial evaluator: a chunk is plain Lua,
-- the body of a function of `...` whose free names are fields of its
-- environment, or a checked Nupp module compiled as a module instance
-- (`nupp.compiler.vm.corechunk`). Each fixture is compiled through
-- `functiongraph` alone and again routed (`nupp.compiler.pe.route`); the
-- core runs both, and they answer the same values. Each owner of a fixture
-- is the evaluator's when routed, but those the fixture says fall.
local test = require("assert")
local corechunk = require("nupp.compiler.vm.corechunk")
local program = require("nupp.compiler.vm.programgraph")
local tagged = require("nupp.compiler.vm.taggedprofile")
local route = require("nupp.compiler.pe.route")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local writer = require("nupp.compiler.vm.coreartifact")
local M = {}

local cases = dofile(require("helpers.paths").tests .. "/compiler/pe/differentialcases.lua")
local VERSION, CHUNKS, MODULES = cases.VERSION, cases.CHUNKS, cases.MODULES
local described, bytes, ran, moduleRan = cases.described, cases.bytes, cases.ran, cases.moduleRan

-- Every owner of every chunk is the evaluator's, the chunk function of
-- `...` and the initializer that makes it included: none falls to
-- functiongraph but those of the chunks marked.
function M.everyChunkOwnerIsBuiltByTheEvaluator()
    local refused = {}
    for _, case in ipairs(CHUNKS) do
        if case.falls then
            goto continue
        end
        local profile = route.profile(tagged.forVersion(VERSION))
        local compiled = program.compile(described(case), profile)
        for _, owner in ipairs(compiled.catalog.owners) do
            local taken = route.taken(profile, owner)
            if taken ~= true and (owner.kind == "function" or owner.kind == "module") then
                refused[
                    #refused + 1
                ] = case.name .. " " .. tostring(
                    owner.name
                ) .. ": " .. (type(taken) == "table" and table.concat(taken, "; ") or tostring(taken))
            end
        end
        ::continue::
    end
    test.eq(#refused, 0, table.concat(refused, "\n"))
end

-- Both lowerings of each chunk run to the same values, which are the
-- chunk's where it records them.
function M.routedChunksRunAsFunctiongraphsDo()
    local differing = {}
    for _, case in ipairs(CHUNKS) do
        local lowered = ran(case, bytes(case, tagged.forVersion(VERSION)))
        assert(lowered:find("^boolean:true"), case.name .. ": " .. lowered)
        if case.expected then
            test.eq(lowered, case.expected, case.name)
        end
        local routed = ran(case, bytes(case, route.profile(tagged.forVersion(VERSION))))
        if routed ~= lowered then
            differing[#differing + 1] = case.name .. ": " .. routed .. " for " .. lowered
        end
    end
    test.eq(#differing, 0, table.concat(differing, "\n"))
end

-- Neither builds a `goto` past the declaration of an owner, which closes
-- where its block ends and so past the label, and each says where. What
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
        local profile = route.profile(tagged.forVersion(VERSION))
        local seen = 0
        for _, owner in ipairs(catalog.owners) do
            if owner.kind == "function" and owner.name == "passes" then
                seen = seen + 1
                local built, lowered = pcall(program.ownerGraph, catalog, owner, profile)
                test.eq(built, false, name)
                assert(tostring(lowered):find("a goto skips an owner's declaration", 1, true), lowered)
                test.eq(
                    route.taken(profile, owner)[1],
                    "core form: unsupported goto past an owner's declaration at 10:" .. column,
                    name
                )
            end
        end
        test.eq(seen, 1, name)
    end
end

-- `functiongraph` fails on a `continue` written in an operand of a `repeat`
-- body that then declares an owner ("branch restored a released held-value
-- handle"), so only the evaluator's answer is held here.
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
    local fell = {}
    local answer = moduleRan(case, route.profile(tagged.forVersion(VERSION)), fell)
    test.eq(answer, "string: string:o2 c2")
    test.eq(#fell, 0, table.concat(fell, "\n"))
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
-- test; and where an outer block's label has the same name. `functiongraph`
-- refuses or misreads each, so only the evaluator's answer is held here.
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
            goto continue
        end
        local second = open(10 * n)
        ::continue::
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
                goto continue
            end
            else -> n * 10
        end
        tell(value)
        ::continue::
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
                    goto continue
                end
                yield i
            end)
            tell(value)
        end
        local last = open(100 + n)
        ::continue::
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
                goto continue
            end
            tell("a")
            ::continue::
            tell("b")
        end
        if a then
            goto continue
        end
        tell("c")
        ::continue::
    end
]],
            expected = "b a b | b c a b c"
        }
    }
    for _, case in ipairs(cases) do
        local fell = {}
        local answer = moduleRan(
            {
                name = case.name,
                prelude = TELLING,
                text = "local function f(a: any): string\n    log = {}\n"
                .. case.body
                .. "    return table.concat(log, \" \")\nend\nreturn f(true) .. \" | \" .. f(nil)\n"
            },
            route.profile(tagged.forVersion(VERSION)),
            fell
        )
        test.eq(answer, "string:" .. case.expected, case.name)
        test.eq(#fell, 0, table.concat(fell, "\n"))
    end
end

-- A module instance answers what its fragment says through `functiongraph`,
-- and the same routed, where the evaluator built each of its owners but
-- those the fragment says fall: an answer `functiongraph` gave for the
-- evaluator says nothing of the evaluator.
function M.moduleInstancesRunAsFunctiongraphsDo()
    local differing = {}
    for _, case in ipairs(MODULES) do
        test.eq(moduleRan(case, tagged.forVersion(VERSION)), case.expected, case.name)
        local fell = {}
        local routed = moduleRan(case, route.profile(tagged.forVersion(VERSION)), fell)
        if routed ~= case.expected then
            differing[#differing + 1] = case.name .. ": " .. routed .. " for " .. case.expected
        end
        local met = {}
        for _, owner in ipairs(fell) do
            local said = false
            for at, pattern in ipairs(case.falls or {}) do
                if owner.why:find(pattern, 1, true) then
                    said, met[at] = true, true
                end
            end
            if not said then
                differing[#differing + 1] = case.name .. ": functiongraph built " .. owner.name .. ": " .. owner.why
            end
        end
        for at, pattern in ipairs(case.falls or {}) do
            if not met[at] then
                differing[#differing + 1] = case.name .. ": no owner fell for: " .. pattern
            end
        end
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
        local chunk = writer.chunk(executable.fromChecked(compiled, VERSION, true))
        local held = rawget(_G, "arg")
        rawset(_G, "arg", given)
        local ok, value = pcall(function()
            return assert(load(chunk, "@pechunk-script.nupp", "b"))
        end)
        rawset(_G, "arg", held)
        assert(ok, value)

        return value, catalog
    end

    for expected, given in pairs({ab33ca = {"a", "b", "c"}, nilnil00nilnil = {}}) do
        test.eq(answer(tagged.forVersion(VERSION), given), expected)
        local profile = route.profile(tagged.forVersion(VERSION))
        local value, catalog = answer(profile, given)
        test.eq(value, expected)
        for _, owner in ipairs(catalog.owners) do
            if owner.kind == "module" and owner.scope.name == "pechunkscript" then
                test.eq(route.taken(profile, owner), true, "the script's initializer is the evaluator's")
            end
        end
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
    local holds = top("local f = function(): integer return 1 end\n" .. before)
    test.eq(top("local f = function(): integer return 5 end\n" .. before), holds, "a held function's body changed")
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
