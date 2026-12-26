-- Every search strategy against the plain Pike VM: random patterns over a
-- small alphabet, each searched through the public API, which picks
-- prefilters, literal fast paths and engines as it sees fit, and through the
-- program run alone at every position. Both must report the same matches with
-- the same groups.
local check = require("assert")
local regex = require("regex")
local parser = require("regex.internal.parser")
local scanner = require("regex.internal.scanner")
local compiler = require("regex.internal.compiler")
local pikevm = require("regex.internal.pikevm")
local text = require("regex.internal.text")
local literals = require("regex.internal.literals")
local prefilter = require("regex.internal.prefilter")
local backtrack = require("regex.internal.backtrack")

local M = {}

-- A small deterministic generator, so a failure reproduces from its seed.
local function generator(seed)
    local state = seed
    return function(n)
        state = (state * 1103515245 + 12345) % 2147483648
        return state % n + 1
    end
end

local ATOMS = {
    "a",
    "b",
    "c",
    "ab",
    "ba",
    "abc",
    "A",
    " ",
    "\\n",
    ".",
    "[ab]",
    "[^a]",
    "[a-c]",
    "\\w",
    "\\W",
    "\\s",
    "\\d",
    "\\b",
    "\\B",
    "^",
    "$",
    "(?m:^)",
    "(?m:$)",
    "é",
    "ſ",
    "k",
    "(?i:k)",
    "(?i:s)",
    "(?i:ab)",
    "\\x{212A}",
    "[é-ü]",
    "\\p{Greek}",
    "\\b{start}",
    "\\b{end}",
    "(?-u:\\b)",
}

local SUBJECTS = {"a", "b", "c", "ab", "abc", "A", "B", " ", "\n", "é", "ſ", "K", "s", "S", "1", "α", "\xff"}

local function pattern(random, depth)
    local choice = random(depth > 2 and 3 or 8)
    if choice <= 3 then
        return ATOMS[random(#ATOMS)]
    elseif choice == 4 then
        return pattern(random, depth + 1) .. pattern(random, depth + 1)
    elseif choice == 5 then
        return pattern(random, depth + 1) .. "|" .. pattern(random, depth + 1)
    elseif choice == 6 then
        local forms = {"(", "(?:", "(?<n>", "(?i:"}
        return forms[random(#forms)] .. pattern(random, depth + 1) .. ")"
    elseif choice == 7 then
        local suffixes = {"*", "+", "?", "{2}", "{1,3}", "*?", "+?", "??", "{0,2}?"}
        return "(?:" .. pattern(random, depth + 1) .. ")" .. suffixes[random(#suffixes)]
    end

    return pattern(random, depth + 1) .. pattern(random, depth + 1) .. pattern(random, depth + 1)
end

local function subject(random)
    local parts = {}
    for index = 1, random(12) - 1 do
        parts[index] = SUBJECTS[random(#SUBJECTS)]
    end

    return table.concat(parts)
end

-- Every match as the public API reports it, groups included.
local function public(re, s)
    local found = {}
    for m in re:each(s) do
        local spans = {}
        for group = 0, re.groups do
            local first, last = m:span(group)
            spans[#spans + 1] = tostring(first) .. "-" .. tostring(last)
        end
        found[#found + 1] = table.concat(spans, ",")
    end

    return table.concat(found, " ")
end

-- Every match from the Pike VM alone, with no fast path, and a prefilter
-- when given one.
local function reference(program, groups, s, filter)
    local scratch = pikevm.scratch()
    local slots = program.slots
    local found = {}
    local at = 1
    local lastend = -1
    local cursor = filter and prefilter.cursor(filter)
    while at <= #s + 1 do
        local out = {}
        if not pikevm.search(program, scratch, s, at, false, slots, out, nil, filter, cursor) then
            break
        end
        local after = out[2]
        if out[1] == after and after == lastend then
            at = text.advance(s, at)
        else
            local spans = {}
            for group = 0, groups do
                local first = out[2 * group + 1]
                local last = out[2 * group + 2]
                if first == nil or first < 0 then
                    spans[#spans + 1] = "nil-nil"
                else
                    spans[#spans + 1] = tostring(first) .. "-" .. tostring(last - 1)
                end
            end
            found[#found + 1] = table.concat(spans, ",")
            at = after
            lastend = after
        end
    end

    return table.concat(found, " ")
end

-- The backtracker and the anchored Pike VM agree on the match starting at
-- every position.
local function anchored(source, program, s)
    local scratch = pikevm.scratch()
    local tracker = backtrack.new()
    for at = 1, #s + 1 do
        local want, got = {}, {}
        local found = pikevm.search(program, scratch, s, at, true, program.slots, want, nil, nil, nil)
        local tracked = backtrack.search(program, tracker, s, at, #s + 1, program.slots, got)
        local same = found == tracked
        if found and tracked then
            same = table.concat(want, ",", 1, program.slots) == table.concat(got, ",", 1, program.slots)
        end
        if not same then
            error(string.format("%q on %q at %d: the backtracker disagrees with the Pike VM", source, s, at), 0)
        end
    end
end

local function compare(source, subjects)
    local re = regex.trycompile(source)
    if re == nil then
        return 0
    end
    local ast = assert(parser.parse(source, scanner.Flags(), scanner.Limits()))
    local program = compiler.lower(ast)
    local filter = prefilter.build(program)
    for _, s in ipairs(subjects) do
        local want = reference(program, re.groups, s)
        local got = public(re, s)
        if want ~= got then
            error(string.format("%q on %q: engines report %s, the Pike VM %s", source, s, got, want), 0)
        end
        local filtered = reference(program, re.groups, s, filter)
        if want ~= filtered then
            error(string.format("%q on %q: a prefilter reports %s, the Pike VM %s", source, s, filtered, want), 0)
        end
        anchored(source, program, s)
        check(re:test(s) == (want ~= ""), string.format("%q on %q: test disagrees", source, s))
    end

    return 1
end

function M.randomPatternsAgreeWithThePikeVM()
    local random = generator(20261222)
    local compared = 0
    for _ = 1, 600 do
        local source = pattern(random, 0)
        local subjects = {}
        for index = 1, 6 do
            subjects[index] = subject(random)
        end
        compared = compared + compare(source, subjects)
    end
    check(compared > 400, "too few patterns compiled: " .. compared)
end

function M.literalPatternsAgreeWithThePikeVM()
    local haystack = "sam samwise Samwise SAM ſam xsamwisex samsam\nabc abd abcd"
    for _, source in ipairs({
        "sam",
        "samwise|sam",
        "sam|samwise",
        "(?i)sam",
        "(?i)samwise",
        "abc|abd|ab",
        "a(?:b|bc)d?",
        "x?sam",
        "(?:sam){2}",
        "sam(?:wise)?",
        "(?:sam)??wise",
        "",
        "[^\\s\\S]",
        "sam[^\\s\\S]",
        "\\bsam\\b",
        "(sam)",
        "abc|b|c|d|e|f|g|h|i|j",
        "(?i)ſ",
        "\\w+wise",
        "[ab]+",
    }) do
        compare(source, {haystack, "", "s", "samwis", haystack .. "sam"})
    end
end

function M.searchesThatLeaveTheDfaAgreeWithThePikeVM()
    -- Unicode word boundaries beside multi-byte scalars, and empty matches
    -- that could fall inside one.
    local haystack = "héllo wörld ſtraße \xff\xe2\x82 K-12 αβγ"
    for _, source in ipairs({
        "\\b\\w+\\b",
        "\\B",
        "\\b",
        "",
        "x*",
        "(?:)",
        "\\b{start}\\w",
        "\\w\\b{end}",
        "(\\w+)\\b",
        "(?-u:\\b)\\w",
        "(?m)^\\w*$",
        "(?i)STRASSE|straße",
        "(?:é|\\b)*",
    }) do
        compare(source, {haystack, "é", "\xe2\x82", ""})
    end
end

function M.matchesAtEveryVectorWidthAgree()
    -- Candidates and matches straddling the widths a vectorized byte search
    -- works in, at the start, the end and between them.
    local subjects = {}
    for _, width in ipairs({1, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129}) do
        local filler = string.rep("x", width - 1)
        subjects[#subjects + 1] = filler .. "sam" .. filler
        subjects[#subjects + 1] = filler .. "Samwise" .. filler .. "é" .. "SAM"
        subjects[#subjects + 1] = filler .. "1"
    end
    for _, source in ipairs({"sam", "(?i)sam", "samwise|sam|wise", "\\d", "x\\d", "[sS]am\\w*", "(?i)samwise|é"}) do
        compare(source, subjects)
    end
end

local function program(source)
    local ast = assert(parser.parse(source, scanner.Flags(), scanner.Limits()))
    return compiler.lower(ast)
end

function M.exactLiteralsKeepPreferenceOrder()
    local list = literals.exact(program("samwise|sam"), 8)
    check(list and table.concat(list, ",") == "samwise,sam")
    list = literals.exact(program("(?:a|ab)(?:c|bcd)"), 8)
    check(list and table.concat(list, ",") == "ac,abcd,abc,abbcd")
    list = literals.exact(program("ab??"), 8)
    check(list and table.concat(list, ",") == "a,ab")
    check(literals.exact(program("a*"), 8) == nil)
    check(literals.exact(program("\\ba"), 8) == nil)
    check(literals.exact(program("(a)"), 8) == nil)
    list = literals.exact(program("[^\\s\\S]"), 8)
    check(list and #list == 0)
end

function M.prefixesCoverEveryMatch()
    local list = literals.prefixes(program("(?i)sherlock"))
    check(list and #list > prefilter.MAXFEW and #list <= literals.MAXPREFIXES, "(?i)sherlock")
    list = literals.prefixes(program("foo\\w+|bar"))
    check(list and table.concat(list, ",") == "bar,foo", "foo\\w+|bar")
    check(literals.prefixes(program("a*")) == nil, "a*")
    check(literals.prefixes(program("\\w")) == nil, "\\w")
    local first = literals.firstbytes(program("\\d+"))
    check(first and first[0x31 + 1] and not first[0x61 + 1], "\\d+")
    first = literals.firstbytes(program("(?s:.)"))
    check(first and first[0xe2 + 1] and not first[0x80 + 1], "(?s:.)")
end

return M
