-- The regex engine's Unicode tables and case folding. Each table is pinned
-- by its range count, scalar count and a hash of its ranges, so a change to
-- the generator or the Unicode version shows up here as a deliberate edit.
local check = require("assert")
local unicode = require("regex.internal.unicode")
local sets = require("regex.internal.sets")
local data = require("regex.internal.unicodedata")

local M = {}

local PINNED = "Greek=37/520/3231472543 Latin=40/1653/1374268673 Lu=673/1906/2992390872"
    .. " L=694/158172/2869352239 Nd=72/770/3945340644 word=817/162226/3216976111 space=10/25/704151219"
    .. " emoji=150/1447/3592480699 greekext=45/533/3741185621 wbnumeric=79/784/3240788728"

local function hash(ranges)
    local value = 0
    for index = 1, #ranges do
        value = (value * 31 + ranges[index]) % 4294967291
    end

    return value
end

local function pin(ranges)
    return #ranges // 2 .. "/" .. sets.size(ranges) .. "/" .. hash(ranges)
end

function M.theTablesAreTheirPinnedUnicodeVersion()
    check(data.VERSION == "18.0.0")
end

function M.tablesArePinned()
    local actual = {
        Greek = pin(unicode.script("Greek")),
        Latin = pin(unicode.script("Latn")),
        Lu = pin(unicode.category("Lu")),
        L = pin(unicode.category("Letter")),
        Nd = pin(unicode.digit()),
        word = pin(unicode.word()),
        space = pin(unicode.space()),
        emoji = pin(unicode.property("Emoji")),
        greekext = pin(unicode.scriptextension("Greek")),
        wbnumeric = pin(unicode.valued("wb", "Numeric")),
    }
    local parts = {}
    for _, key in ipairs({"Greek", "Latin", "Lu", "L", "Nd", "word", "space", "emoji", "greekext", "wbnumeric"}) do
        parts[#parts + 1] = key .. "=" .. actual[key]
    end
    local text = table.concat(parts, " ")
    check(text == PINNED, text)
end

function M.namesMatchLoosely()
    check(sets.equal(unicode.named("Uppercase Letter"), unicode.category("Lu")))
    check(sets.equal(unicode.named("isGreek"), unicode.script("Greek")))
    check(sets.equal(unicode.named("WHITE_SPACE"), unicode.space()))
    check(sets.equal(unicode.valued("sc", "grek"), unicode.script("Greek")))
    check(sets.equal(unicode.valued("General-Category", "Nd"), unicode.digit()))
    -- `sc` is the currency symbol category when bare, not the Script property.
    check(sets.equal(unicode.named("sc"), unicode.category("Currency_Symbol")))
    check(unicode.named("NotAProperty") == nil)
    check(sets.equal(unicode.named("any"), sets.full()))
    check(sets.size(unicode.named("ascii")) == 128)
end

function M.unknownIsEverythingWithoutAScript()
    local unknown = unicode.script("Unknown")
    check(sets.contains(unknown, 0x10ffff))
    check(not sets.contains(unknown, 65))
end

function M.scriptExtensionsWidenScripts()
    -- U+0342 is Inherited, but its extensions name Greek.
    check(not sets.contains(unicode.script("Greek"), 0x342))
    check(sets.contains(unicode.scriptextension("Greek"), 0x342))
end

function M.foldingClosesOverWholeOrbits()
    check(sets.equal(unicode.fold({107, 107}), sets.canonical({75, 75, 107, 107, 0x212a, 0x212a})))
    check(sets.equal(unicode.fold({115, 115}), sets.canonical({83, 83, 115, 115, 0x17f, 0x17f})))
    check(sets.equal(unicode.fold({0x3c3, 0x3c3}), sets.canonical({0x3a3, 0x3a3, 0x3c2, 0x3c3})))
    check(sets.equal(unicode.fold({0x212a, 0x212a}), sets.canonical({75, 75, 107, 107, 0x212a, 0x212a})))
    check(sets.equal(unicode.foldascii({97, 99}), {65, 67, 97, 99}))
    check(sets.equal(unicode.fold({49, 57}), {49, 57}))
end

function M.setOperationsStayCanonical()
    local a = sets.canonical({5, 10, 1, 3, 4, 4, 20, 30})
    check(sets.equal(a, {1, 10, 20, 30}))
    check(sets.equal(sets.intersect(a, {8, 25}), {8, 10, 20, 25}))
    check(sets.equal(sets.subtract(a, {2, 21}), {1, 1, 22, 30}))
    check(sets.equal(sets.symmetric({1, 5}, {3, 8}), {1, 2, 6, 8}))
    local everything = sets.complement({})
    check(not sets.contains(everything, 0xd800) and sets.contains(everything, 0xe000))
    check(sets.equal(sets.complement(everything), {}))
end

return M
