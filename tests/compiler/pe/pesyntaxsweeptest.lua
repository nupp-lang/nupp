-- Every kind of operand where every construct takes one, and every kind of
-- statement in every kind of block (`syntaxsweep.lua`): each pair the checker
-- takes compiles, and an operand that is its class's plain value answers as a
-- name of that value does there. A run holds a slice of the pairs that has every
-- place, statement, block and surrounding in it; the whole product is
-- `NUPP_SYNTAX_SWEEP=all`, which takes hours.
local test = require("assert")
local corechunk = require("nupp.compiler.vm.corechunk")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local M = {}

local sweep = dofile(require("helpers.paths").tests .. "/compiler/pe/syntaxsweep.lua")

local regex = require("regex")
local NAMEPATTERN = regex.compile([[[A-Za-z]+]])
local NAMEDPATTERN = regex.compile([[main\.nupp:([0-9]+)]])
local NUMBERPATTERN = regex.compile([[^#([0-9]+)$]])
local NAME = "main.nupp"

-- What the evaluator does not build yet, by what the refusal says.
local UNSUPPORTED = {
    "owning temporary in a condition",
    -- `pcall` of a function literal whose closure takes an owner of it.
    "a transfer of an owner the function does not hold",
    "a type test against tarray",
    "numeric for step must be a number"
}

-- An optional call last in these is built twice, which refuses the whole
-- program without naming its place.
local OPTIONAL_LAST = {selectCount = true, packArgument = true, yieldArgument = true}

-- Where only some paths make an operand, which an owner is refused in. A slice
-- leaves those pairs out: each costs the program another compile.
local CONDITIONAL = {}
for namematch in NAMEPATTERN:each(
    (
        [[
    andLeft andRight orLeft orRight coalesceRight compoundCoalesce ternaryTest ternaryYes ternaryNo ifTest ifNotTest
    elseifTest whileTest repeatTest switchGuard switchResult switchElse safeArgument safeMethodArgument safeKey
]]
    )
) do
    local name = namematch.text
    CONDITIONAL[name] = true
end

-- The environment modules are checked in is made by the first compile.
assert(corechunk.compileProgram("return 1\n", NAME, "@" .. NAME, "main"))

-- The first line of `entries`' program each error of the checker names, as
-- the entries it refuses.
local function rejected(text, first)
    local found = {}
    local tree = parser.parse(text, NAME)
    local errors = tree.errors
    if #errors == 0 then
        errors = checker.check(tree, NAME, corechunk.environmentInUse(), {
            moduleName = "main",
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
    end
    for _, problem in ipairs(errors) do
        if problem.severity == nil or problem.severity == "error" then
            found[problem.line - first + 1] = problem.msg or problem.message
        end
    end

    return found
end

-- The most entries a program holds.
local MOST = 120
local answers

-- What each of `entries` says in `surrounding`, by position: text, `false` for
-- one the checker refuses. Adds what does not compile to `refused`.
function answers(entries, surrounding, class, refused)
    if #entries > MOST then
        -- A function holds a bounded number of blocks.
        local said = answers({table.unpack(entries, 1, MOST)}, surrounding, class, refused)
        local rest = answers({table.unpack(entries, MOST + 1)}, surrounding, class, refused)
        for index, what in pairs(rest) do
            said[index + MOST] = what
        end
        return said
    end
    local kept, said = {}, {}
    for index, entry in ipairs(entries) do
        kept[index] = {entry = entry, at = index, code = entry.code}
    end
    while #kept > 0 do
        local text, first = sweep.program(kept, surrounding, class)
        local gone = rejected(text, first)
        local bytes, problem = nil, nil
        if next(gone) == nil then
            bytes, problem = corechunk.compileProgram(text, NAME, "@" .. NAME, "main")
            if not bytes then
                local line = nil
                for namedmatch in NAMEDPATTERN:each(tostring(problem)) do
                    local named = namedmatch:get(1)
                    line = tonumber(named)
                end
                local at = line and line - first + 1
                assert(kept[at], "a program of the sweep does not compile: " .. tostring(problem))
                gone[at] = problem
                refused[#refused + 1] = {entry = kept[at].entry, problem = tostring(problem)}
            end
        end
        if bytes then
            local at, ended, real = nil, false, print
            rawset(_G, "print", function(value)
                local number = NUMBERPATTERN:find(tostring(value))?.:get(1)
                if number then
                    at = kept[tonumber(number)].at
                    said[at] = said[at] or ""
                elseif value == "#end" then
                    ended = true
                else
                    said[at] = said[at] .. tostring(value) .. ";"
                end
            end)
            local ok, why = pcall(load, bytes, "@" .. NAME, "b")
            rawset(_G, "print", real)
            if ok and ended then
                return said
            end
            -- An operand of another value than its class's may raise there.
            local stopped = at and entries[at]
            assert(
                stopped and stopped.differs,
                "a program of the sweep stops at " .. tostring(stopped and stopped.name) .. ": " .. tostring(why)
            )
            for index, entry in ipairs(kept) do
                said[entry.at] = nil
                gone[index] = entry.at == at and "raises" or nil
            end
        end
        local left = {}
        for index, entry in ipairs(kept) do
            if gone[index] then
                said[entry.at] = false
            else
                left[#left + 1] = entry
            end
        end
        if #left == #kept then
            local line, problem = next(gone)
            error("the checker refuses the sweep at line " .. line + first - 1 .. ": " .. problem .. "\n" .. text)
        end
        kept = left
    end

    return said
end

-- Fails for each of `refused` that is not `UNSUPPORTED`, and for each of
-- `differing`.
local function report(refused, differing)
    for _, item in ipairs(refused) do
        local known = false
        for _, reason in ipairs(UNSUPPORTED) do
            known = known or item.problem:has(reason)
        end
        if not known then
            differing[#differing + 1] = item.entry.name .. " (" .. item.entry.code .. "): " .. item.problem
        end
    end
    test.eq(#differing, 0, table.concat(differing, "\n"))
end

local ALL = os.getenv("NUPP_SYNTAX_SWEEP") == "all"

-- The slice of class `className`'s pairs in `surrounding`: one operand in
-- `stride` of each place in `spread`, another in each place and surrounding.
local function operandsAnswerAlike(className, surroundings, spread, stride)
    local refused, differing, tried = {}, {}, 0
    for s, surrounding in ipairs(sweep.SURROUNDINGS) do
        if ALL or surroundings[surrounding[1]] then
            local entries, class = {}, sweep.CLASSES[className]
            for g, group in ipairs(sweep.groups()) do
                if group.className == className
                    and not group.odd
                    and (ALL or group.narrow or (g + s) % spread == 0)
                then
                    local plain = nil
                    for o, entry in ipairs(group.entries) do
                        local named = entry.name == "name"
                        if (named or ALL or (o + g // spread + s) % stride == 0)
                            and not entry.leaves
                            and (ALL or not (entry.owner and CONDITIONAL[group.place]))
                            and not (entry.name:lower():has("safecall") and OPTIONAL_LAST[group.place])
                            and (not entry.varargs or surrounding.varargs)
                        then
                            entry.group = group
                            entries[#entries + 1] = entry
                            plain = named and #entries or plain
                        end
                    end
                    for _, entry in ipairs(group.entries) do
                        entry.plain = plain
                    end
                end
            end
            local said = answers(entries, surrounding, class, refused)
            for index, entry in ipairs(entries) do
                local place = entry.group.name
                if said[index] then
                    tried = tried + 1
                    local expected = said[entry.plain]
                    if expected and not entry.differs and said[index] ~= expected then
                        differing[
                            #differing + 1
                        ] = ("%s in %s @%s: %s for %s"):format(entry.name, place, surrounding[1], said[index], expected)
                    end
                end
            end
        end
    end
    report(refused, differing)

    return tried
end

-- Integers: every place that takes one, in one of three surroundings.
-- base-passes: the deleted lowering built what the evaluator refused
function M.integersAnswerAlikeWhereverTheyStand()
    local tried = operandsAnswerAlike("int", {module = true, topLoop = true, ["function"] = true}, 3, 48)
    assert(tried > 250, "the slice holds " .. tried .. " pairs")
end

-- Every other class of value, in one surrounding each: an eighth of the places,
-- and every place that takes no integer.
-- base-passes: the deleted lowering built what the evaluator refused
function M.otherValuesAnswerAlikeWhereverTheyStand()
    local tried = 0
    for className, surrounding in pairs({
        num = "module",
        str = "functionLoop",
        bool = "afterReturn",
        rec = "arm",
        tab = "top",
        fn = "function"
    }) do
        tried = tried + operandsAnswerAlike(className, {[surrounding] = true}, 8, 32)
    end
    assert(tried > 300, "the slice holds " .. tried .. " pairs")
end

-- A third of the kinds of statement in each kind of block, another in the next,
-- say what they do alone.
function M.statementsSayTheSameInEveryBlock()
    local refused, differing, tried = {}, {}, 0
    local class, alone = sweep.CLASSES.int, nil
    local slices = {}
    for g, group in ipairs(sweep.groups()) do
        if group.statements then
            alone = alone or answers(group.entries, sweep.SURROUNDINGS[1], class, refused)
            for s, surrounding in ipairs(sweep.SURROUNDINGS) do
                if ALL or s == g % #sweep.SURROUNDINGS + 1 then
                    slices[surrounding] = slices[surrounding] or {}
                    for index, entry in ipairs(group.entries) do
                        if ALL or (index + g) % 3 == 0 then
                            entry.group, entry.alone = group, alone[index]
                            table.insert(slices[surrounding], entry)
                        end
                    end
                end
            end
        end
    end
    for surrounding, entries in pairs(slices) do
        local said = answers(entries, surrounding, class, refused)
        for index, entry in ipairs(entries) do
            if said[index] and entry.alone then
                tried = tried + 1
                if not said[index]:has(entry.alone) then
                    differing[
                        #differing + 1
                    ] = (
                        "%s in %s @%s: %s for %s"
                    ):format(entry.name, entry.group.name, surrounding[1], said[index], entry.alone)
                end
            end
        end
    end
    report(refused, differing)
    assert(tried > 300, "the slice holds " .. tried .. " pairs")
end

-- A statement that makes an owner closes it before the next statement runs, in
-- a `do` expression and in a switch's arm as anywhere: it says there what it
-- says alone, and what the next says after it. Every place holds one such
-- operand, an or-exit that stays among them, in one of the five surroundings.
function M.ownersCloseBeforeTheNextStatement()
    local refused, differing, tried = {}, {}, 0
    local class, slices, all = sweep.CLASSES.int, {}, {}
    local plain = sweep.ORDERED[1]
    for g, group in ipairs(sweep.groups()) do
        local taken = 0
        for _, entry in ipairs(group.entries) do
            local wanted = false
            if group.name == "statement plain" then
                wanted = entry.name:startswith("owner")
            elseif group.className == "int" and entry.owner and not entry.leaves and not CONDITIONAL[group.place] then
                taken = taken + 1
                wanted = ALL or (taken + g) % 8 == 0
            end
            if wanted then
                entry.group = group
                all[#all + 1] = entry
                for s = 2, #sweep.ORDERED do
                    if ALL or group.statements or s == (g // 8 + g) % 5 + 2 then
                        slices[s] = slices[s] or {}
                        table.insert(slices[s], entry)
                    end
                end
            end
        end
    end
    for index, said in pairs(answers(all, plain, class, refused)) do
        all[index].alone = said
    end
    for s, entries in pairs(slices) do
        for index, said in pairs(answers(entries, sweep.ORDERED[s], class, refused)) do
            local entry = entries[index]
            if said and entry.alone then
                tried = tried + 1
                if said ~= entry.alone then
                    differing[
                        #differing + 1
                    ] = (
                        "%s in %s @%s: %s for %s"
                    ):format(entry.name, entry.group.name, sweep.ORDERED[s][1], said, entry.alone)
                end
            end
        end
    end
    report(refused, differing)
    assert(tried > 100, "the slice holds " .. tried .. " pairs")
end

-- A generic function that does something before it calls what it is given answers,
-- raises, yields and closes what its caller does, with an owner or without.
function M.genericFunctionsHandOnWhatTheyAreGiven()
    local refused, differing, tried = {}, {}, 0
    local entries = {}
    for index, entry in ipairs(sweep.generics()) do
        if ALL or index % 3 == 0 then
            entry.name, entry.group = "generic " .. entry.name, {name = "generics"}
            entries[#entries + 1] = entry
        end
    end
    for index, said in pairs(answers(entries, sweep.SURROUNDINGS[1], sweep.CLASSES.int, refused)) do
        local entry = entries[index]
        tried = tried + 1
        if said ~= entry.expected then
            differing[
                #differing + 1
            ] = ("%s (%s): %s for %s"):format(entry.name, entry.code, tostring(said), entry.expected)
        end
    end
    report(refused, differing)
    assert(tried > 150, "the slice holds " .. tried .. " programs")
end

return M
