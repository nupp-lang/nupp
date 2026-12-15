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

local cases = dofile(require("helpers.paths").tests .. "/compiler/pe/differentialcases.lua")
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

-- A `goto` past the declaration of an owner, which closes where its block
-- ends and so past the label, is refused where the owner is declared. What
-- never runs is refused too: evaluation proves it of the last three, and the
-- source alone decides.
function M.aGotoPastAnOwnersDeclarationIsRefused()
    local bodies = {
        plain = "if a then goto past end local owner = open(1) ::past:: print(1)",
        dropped = "if a then goto past end local owner = open(1) own.drop(owner) ::past:: print(1)",
        repeated = "repeat if a then goto past end local owner = open(1) ::past:: until true",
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
