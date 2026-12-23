-- The regex parser: the IR it builds, the sets atoms resolve to, and the
-- byte span of each refusal.
local check = require("assert")
local parser = require("regex.internal.parser")
local scanner = require("regex.internal.scanner")
local syntax = require("regex.internal.syntax")
local sets = require("regex.internal.sets")

local M = {}

local function parse(source, flags)
    return parser.parse(source, flags or scanner.Flags(), scanner.Limits())
end

local function rootset(source, flags)
    local ast, problem = parse(source, flags)
    assert(ast, problem and problem.message)
    local node = ast.nodes[ast.root]
    check(node.kind == syntax.SET, source .. " is not one set")

    return ast.sets[node.value]
end

function M.atomsResolveToCanonicalSets()
    check(sets.equal(rootset("[a-cx]"), {97, 99, 120, 120}))
    check(sets.equal(rootset("[^\\x00-\\x{10FFFF}]"), {}))
    check(sets.equal(rootset("[[:digit:]a]"), {48, 57, 97, 97}))
    check(sets.equal(rootset("[[:^alpha:]&&[:ascii:]]"), {0, 64, 91, 96, 123, 127}))
    check(sets.equal(rootset("[a-z--[aeiou]]"), {98, 100, 102, 104, 106, 110, 112, 116, 118, 122}))
    check(sets.equal(rootset("[a-c~~b-d]"), {97, 97, 100, 100}))
    check(sets.equal(rootset("[]a]"), {93, 93, 97, 97}))
    check(sets.equal(rootset("[-a]"), {45, 45, 97, 97}))
    check(sets.equal(rootset("[a-]"), {45, 45, 97, 97}))
    check(sets.equal(rootset("(?i)k"), sets.canonical({75, 75, 107, 107, 0x212a, 0x212a})))
    check(sets.equal(rootset("(?i-u)k"), {75, 75, 107, 107}))
    check(sets.equal(rootset("(?i)[^k]"), sets.complement(sets.canonical({75, 75, 107, 107, 0x212a, 0x212a}))))
    check(sets.equal(rootset("\\x{263a}"), {0x263a, 0x263a}))
    check(sets.equal(rootset("\\u263A"), {0x263a, 0x263a}))
    check(sets.equal(rootset("(?-u)\\d"), {48, 57}))
    check(sets.equal(rootset("(?s)."), sets.full()))
    check(sets.equal(rootset("(?R)."), sets.subtract(sets.full(), {10, 10, 13, 13})))
end

function M.equalSetsAreInterned()
    local ast = parse("a[a]b(?:a)")
    check(#ast.sets == 2)
end

function M.groupsAreNumberedAndNamed()
    local ast = parse("(a)(?<x>b)(?:c)(?P<y>d)")
    check(ast.groups == 4)
    check(ast.names.x == 2 and ast.names.y == 3)
    check(ast.groupnames[1] == false and ast.groupnames[2] == "x")
end

function M.flagsLastToTheEndOfTheirGroup()
    local ast = parse("a(?i)b|c")
    local root = ast.nodes[ast.root]
    check(root.kind == syntax.ALTERNATE)
    local c = ast.nodes[root.children[2]]
    check(sets.equal(ast.sets[c.value], {67, 67, 99, 99}))
    local scoped = parse("(?i:a)a")
    local concat = scoped.nodes[scoped.root]
    check(sets.equal(scoped.sets[scoped.nodes[concat.children[2]].value], {97, 97}))
end

function M.extendedModeSkipsSpaceAndComments()
    local ast = parse("(?x) a b # c\n c")
    check(#ast.nodes[ast.root].children == 3)
    check(sets.equal(rootset("(?x)[ a ]"), {97, 97}))
end

local REFUSED = {
    {"(ab", "unclosed group", 1, 3},
    {"ab)", "unopened group", 3, 3},
    {"a{3,2}", "repetition bounds are out of order", 2, 6},
    {"a{", "unclosed counted repetition", 2, 2},
    {"a{x}", "repetition bound must be a decimal number", 2, 3},
    {"*a", "repetition operator has nothing to repeat", 1, 1},
    {"(?i)*", "repetition operator has nothing to repeat", 5, 5},
    {"a(?=b)", "look-around is not supported", 2, 4},
    {"a(?<!b)", "look-around is not supported", 2, 5},
    {"(a)\\1", "backreferences are not supported", 4, 5},
    {"a++", "possessive repetition is not supported", 1, 3},
    {"(?>a)", "atomic groups are not supported", 1, 3},
    {"\\q", "unrecognized escape", 1, 2},
    {"[\\b]", "escape is not valid in a class", 2, 3},
    {"(?z)", "unknown flag", 3, 3},
    {"(?)", "empty flag group", 1, 3},
    {"(?i-)", "flag negation without a flag", 1, 5},
    {"(?ii)", "repeated flag", 4, 4},
    {"\\p{Klingon}", "unknown Unicode property \"Klingon\"", 1, 11},
    {"[z-a]", "class range is out of order", 2, 4},
    {"[abc", "unclosed class", 1, 4},
    {"\\x{110000}", "escape is not a Unicode scalar value", 1, 10},
    {"\\x{D800}", "escape is not a Unicode scalar value", 1, 8},
    {"\\xG0", "invalid hexadecimal digit", 3, 3},
    {"(?<n>a)(?<n>b)", "duplicate group name \"n\"", 11, 11},
    {"(?<1n>a)", "invalid character in group name", 4, 4},
    {"(?-u).", "pattern can match invalid UTF-8 with Unicode turned off", 6, 6},
    {"(?-u)\\p{L}", "Unicode properties need Unicode turned on", 6, 7},
    {"\\b{middle}", "unknown word boundary \"middle\"", 1, 10},
    {"a\255", "pattern is not valid UTF-8", 2, 2},
}

function M.refusalsNameTheBytesAtFault()
    for _, case in ipairs(REFUSED) do
        local ast, problem = parse(case[1])
        check(ast == nil, case[1] .. " parsed")
        local found = problem.message .. " " .. problem.start .. "-" .. problem.stop
        local wanted = case[2] .. " " .. case[3] .. "-" .. case[4]
        check(found == wanted, case[1] .. ": " .. found .. ", wanted " .. wanted)
    end
end

function M.limitsAreCheckedWhileParsing()
    local limits = scanner.Limits()
    limits.nesting = 3
    check(parser.parse("((a))", scanner.Flags(), limits) ~= nil)
    check(parser.parse("((((a))))", scanner.Flags(), limits) == nil)
    check(parser.parse("[[[[a]]]]", scanner.Flags(), limits) == nil)
    local _, problem = parse("((a{64}){64}){64}")
    check(problem.message == "pattern exceeds its compiled size limit")
end

return M
