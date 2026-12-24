-- Write the regex engine's Unicode tables from the pinned Unicode 18.0.0 UCD.
--
--     lua scripts/generate-regex-unicode.lua UCD_DIRECTORY > src/regex/internal/unicodedata.nupp
--     ./bin/nupp fmt --write src/regex/internal/unicodedata.nupp
--
-- UCD_DIRECTORY is an unpacked UCD.zip: the general categories, scripts,
-- script extensions, binary properties and simple case folding are read from
-- it, and the generated module needs no UCD file at run time.
--
-- A table is a string of six-bit symbols drawn from ALPHABET. Each symbol
-- carries five bits of a number, least significant group first, and its
-- sixth bit says another symbol of the same number follows. A range table is
-- the numbers gap, length for each inclusive range in ascending order: gap is
-- how far the range starts past the end of the previous one (the first counts
-- from -1) and length is its last scalar less its first. A fold table is, for
-- each case-fold orbit in ascending order of its least member, the orbit's
-- size less two, its least member as a gap from the previous orbit's least
-- member, and each further member as a gap from the member before it.
--
-- The script reads its input with plain string searches only.
local VERSION = "18.0.0"
local ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"
local root = assert(arg[1], "usage: lua scripts/generate-regex-unicode.lua UCD_DIRECTORY")

local function trim(text)
    local first, last = 1, #text
    while first <= last and text:byte(first) <= 32 do
        first = first + 1
    end
    while last >= first and text:byte(last) <= 32 do
        last = last - 1
    end

    return text:sub(first, last)
end

-- The fields of a data line with its comment removed, or nil for a line that
-- holds none.
local function fields(line)
    local hash = line:find("#", 1, true)
    if hash then
        line = line:sub(1, hash - 1)
    end
    if trim(line) == "" then
        return nil
    end
    local out = {}
    local at = 1
    while true do
        local semicolon = line:find(";", at, true)
        if not semicolon then
            out[#out + 1] = trim(line:sub(at))
            break
        end
        out[#out + 1] = trim(line:sub(at, semicolon - 1))
        at = semicolon + 1
    end

    return out
end

local function bounds(field)
    local dots = field:find("..", 1, true)
    local first, last
    if dots then
        first = tonumber(field:sub(1, dots - 1), 16)
        last = tonumber(field:sub(dots + 2), 16)
    else
        first = tonumber(field, 16)
        last = first
    end
    assert(first and last and first <= last and last <= 0x10ffff, field)

    return first, last
end

local function each(path, visit)
    local file = assert(io.open(root .. "/" .. path, "r"))
    local header = assert(file:read("l"))
    local base = path
    local slash = 0
    while true do
        local found = base:find("/", slash + 1, true)
        if not found then
            break
        end
        slash = found
    end
    base = base:sub(slash + 1, #base - 4)
    local versioned = header:find(base .. "-" .. VERSION .. ".txt", 1, true)
    -- The emoji data names its version on a later line instead.
    if not versioned and header:find(base .. ".txt", 1, true) then
        for _ = 1, 8 do
            local line = file:read("l") or ""
            versioned = versioned or line:find("Version: " .. VERSION, 1, true)
        end
    end
    assert(versioned, "wrong Unicode version in " .. path)
    for line in file:lines() do
        local parts = fields(line)
        if parts then
            visit(parts)
        end
    end
    assert(file:close())
end

local function add(ranges, first, last)
    ranges[#ranges + 1] = {first, last}
end

local SURROGATE_FIRST, SURROGATE_LAST = 0xd800, 0xdfff

-- Sorted, merged and without surrogates, which no scalar set holds.
local function canonical(ranges)
    table.sort(ranges, function(left, right)
        return left[1] < right[1]
    end)
    local merged = {}
    for _, range in ipairs(ranges) do
        local pieces = {}
        if range[2] < SURROGATE_FIRST or range[1] > SURROGATE_LAST then
            pieces[1] = range
        else
            if range[1] < SURROGATE_FIRST then
                pieces[#pieces + 1] = {range[1], SURROGATE_FIRST - 1}
            end
            if range[2] > SURROGATE_LAST then
                pieces[#pieces + 1] = {SURROGATE_LAST + 1, range[2]}
            end
        end
        for _, piece in ipairs(pieces) do
            local previous = merged[#merged]
            if previous and piece[1] <= previous[2] + 1 then
                previous[2] = math.max(previous[2], piece[2])
            else
                merged[#merged + 1] = {piece[1], piece[2]}
            end
        end
    end

    return merged
end

local function complement(ranges)
    local out = {}
    local next = 0
    for _, range in ipairs(ranges) do
        if range[1] > next then
            add(out, next, range[1] - 1)
        end
        next = range[2] + 1
    end
    if next <= 0x10ffff then
        add(out, next, 0x10ffff)
    end

    return canonical(out)
end

local function number(out, value)
    assert(value >= 0)
    repeat
        local digit = value % 32
        value = value // 32
        if value > 0 then
            digit = digit + 32
        end
        out[#out + 1] = ALPHABET:sub(digit + 1, digit + 1)
    until value == 0
end

local function encodeRanges(ranges)
    local out = {}
    local previous = -1
    for _, range in ipairs(ranges) do
        number(out, range[1] - previous - 1)
        number(out, range[2] - range[1])
        previous = range[2]
    end

    return table.concat(out)
end

-- The loose name a lookup compares: lowercase, without spaces, underscores
-- or hyphens.
local function loose(name)
    local out = {}
    for at = 1, #name do
        local byte = name:byte(at)
        if byte >= 65 and byte <= 90 then
            out[#out + 1] = string.char(byte + 32)
        elseif byte ~= 32 and byte ~= 95 and byte ~= 45 then
            out[#out + 1] = string.char(byte)
        end
    end

    return table.concat(out)
end

-- General categories, kept as their two-letter leaves.
local categories = {}
each("extracted/DerivedGeneralCategory.txt", function(parts)
    local first, last = bounds(parts[1])
    local name = parts[2]
    categories[name] = categories[name] or {}
    add(categories[name], first, last)
end)
categories.Cs = nil

-- Scripts by long name, with the short-name map ScriptExtensions.txt needs.
local scripts = {}
each("Scripts.txt", function(parts)
    local first, last = bounds(parts[1])
    local name = parts[2]
    scripts[name] = scripts[name] or {}
    add(scripts[name], first, last)
end)

local categoryAliases = {}
local scriptAliases = {}
local longScript = {}
each("PropertyValueAliases.txt", function(parts)
    if parts[1] == "gc" then
        local short = parts[2]
        for at = 2, #parts do
            categoryAliases[loose(parts[at])] = short
        end
    elseif parts[1] == "sc" then
        local long = parts[3]
        longScript[parts[2]] = long
        for at = 2, #parts do
            scriptAliases[loose(parts[at])] = long
        end
    end
end)
categoryAliases[loose("Cs")] = nil
categoryAliases[loose("Surrogate")] = nil

-- Every assigned scalar has a script; the rest are Unknown.
do
    local all = {}
    for _, ranges in pairs(scripts) do
        for _, range in ipairs(ranges) do
            all[#all + 1] = {range[1], range[2]}
        end
    end
    scripts.Unknown = complement(canonical(all))
end

-- Script extensions: the scalars listed, and for each script the listed
-- scalars whose list names it.
local listed = {}
local extras = {}
each("ScriptExtensions.txt", function(parts)
    local first, last = bounds(parts[1])
    add(listed, first, last)
    local list = parts[2]
    local at = 1
    while at <= #list do
        local space = list:find(" ", at, true) or (#list + 1)
        local short = list:sub(at, space - 1)
        if short ~= "" then
            local long = assert(longScript[short], short)
            extras[long] = extras[long] or {}
            add(extras[long], first, last)
        end
        at = space + 1
    end
end)

-- Binary properties: two-field lines of the property files.
local properties = {}

local function binary(parts)
    if #parts == 2 then
        local first, last = bounds(parts[1])
        local name = parts[2]
        properties[name] = properties[name] or {}
        add(properties[name], first, last)
    end
end

each("PropList.txt", binary)
each("DerivedCoreProperties.txt", binary)
each("emoji/emoji-data.txt", binary)
each("extracted/DerivedBinaryProperties.txt", binary)

local propertyAliases = {}
each("PropertyAliases.txt", function(parts)
    local long = parts[2]
    if properties[long] then
        for at = 1, #parts do
            propertyAliases[loose(parts[at])] = long
        end
    end
end)
for long in pairs(properties) do
    propertyAliases[loose(long)] = long
end

-- The enumerated break properties, by long property name and long value.
-- A scalar no file lists has the value Other.
local BREAKS = {
    {short = "GCB", long = "Grapheme_Cluster_Break", path = "auxiliary/GraphemeBreakProperty.txt"},
    {short = "WB", long = "Word_Break", path = "auxiliary/WordBreakProperty.txt"},
    {short = "SB", long = "Sentence_Break", path = "auxiliary/SentenceBreakProperty.txt"},
}
local breaks = {}
local breakNames = {}
local breakValueAliases = {}
for _, entry in ipairs(BREAKS) do
    local values = {}
    each(entry.path, function(parts)
        local first, last = bounds(parts[1])
        values[parts[2]] = values[parts[2]] or {}
        add(values[parts[2]], first, last)
    end)
    local all = {}
    for _, ranges in pairs(values) do
        for _, range in ipairs(ranges) do
            all[#all + 1] = {range[1], range[2]}
        end
    end
    values.Other = complement(canonical(all))
    breaks[entry.long] = values
    breakNames[loose(entry.short)] = entry.long
    breakNames[loose(entry.long)] = entry.long
    breakValueAliases[entry.long] = {}
end
each("PropertyValueAliases.txt", function(parts)
    for _, entry in ipairs(BREAKS) do
        if parts[1] == entry.short then
            local long = parts[3]
            for at = 2, #parts do
                breakValueAliases[entry.long][loose(parts[at])] = long
            end
        end
    end
end)

-- Simple case folding orbits: scalars joined whenever one folds to another.
local parent = {}

local function find(scalar)
    local at = scalar
    while parent[at] and parent[at] ~= at do
        at = parent[at]
    end

    return at
end

local function union(left, right)
    parent[left] = parent[left] or left
    parent[right] = parent[right] or right
    local a, b = find(left), find(right)
    if a ~= b then
        if a < b then
            parent[b] = a
        else
            parent[a] = b
        end
    end
end

each("CaseFolding.txt", function(parts)
    local status = parts[2]
    if status == "C" or status == "S" then
        union(tonumber(parts[1], 16), tonumber(parts[3], 16))
    end
end)
local orbits = {}
for scalar in pairs(parent) do
    local leader = find(scalar)
    orbits[leader] = orbits[leader] or {}
    local members = orbits[leader]
    members[#members + 1] = scalar
end
local leaders = {}
for leader, members in pairs(orbits) do
    table.sort(members)
    leaders[#leaders + 1] = leader
end
table.sort(leaders)

local function encodeFolds()
    local out = {}
    local previous = -1
    for _, leader in ipairs(leaders) do
        local members = orbits[leader]
        assert(members[1] == leader and #members >= 2)
        number(out, #members - 2)
        number(out, leader - previous - 1)
        for at = 2, #members do
            number(out, members[at] - members[at - 1] - 1)
        end
        previous = leader
    end

    return table.concat(out)
end

local function sortedKeys(map)
    local keys = {}
    for key in pairs(map) do
        keys[#keys + 1] = key
    end
    table.sort(keys)

    return keys
end

local function key(name)
    local plain = true
    for at = 1, #name do
        local byte = name:byte(at)
        local letter = (byte >= 97 and byte <= 122) or (byte >= 65 and byte <= 90) or byte == 95
        local digit = byte >= 48 and byte <= 57
        if not letter and not (digit and at > 1) then
            plain = false
        end
    end
    if plain and name ~= "and" and name ~= "or" and name ~= "not" and name ~= "end" and name ~= "in" then
        return name
    end

    return "[" .. string.format("%q", name) .. "]"
end

local function chunks(text)
    local out = {}
    local width = 96
    for at = 1, #text, width do
        out[#out + 1] = text:sub(at, at + width - 1)
    end

    return out
end

local function writeString(text, indent)
    local pieces = chunks(text)
    if #pieces <= 1 then
        io.write("\"", text, "\"")
        return
    end
    io.write("table.concat({\n")
    for _, piece in ipairs(pieces) do
        io.write(indent, "    \"", piece, "\",\n")
    end
    io.write(indent, "})")
end

local function writeRangeMap(name, map)
    io.write("\nexport const ", name, ": {[string]: string} = {\n")
    for _, entry in ipairs(sortedKeys(map)) do
        io.write("    ", key(entry), " = ")
        writeString(encodeRanges(canonical(map[entry])), "    ")
        io.write(",\n")
    end
    io.write("}\n")
end

local function writeNameMap(name, map)
    io.write("\nexport const ", name, ": {[string]: string} = {\n")
    for _, entry in ipairs(sortedKeys(map)) do
        io.write("    ", key(entry), " = ", string.format("%q", map[entry]), ",\n")
    end
    io.write("}\n")
end

io.write("@!internal\n")
io.write("-- Generated by scripts/generate-regex-unicode.lua from Unicode ", VERSION, ".\n")
io.write("-- Data license: notices/Unicode-LICENSE.txt. The script describes the\n")
io.write("-- encoding; regex.internal.unicode decodes it.\n")
io.write("module regex.internal.unicodedata\n\n")
io.write("export const VERSION = ", string.format("%q", VERSION), "\n")
io.write("export const ALPHABET = ", string.format("%q", ALPHABET), "\n")
writeRangeMap("CATEGORIES", categories)
writeNameMap("CATEGORYALIASES", categoryAliases)
writeRangeMap("SCRIPTS", scripts)
writeNameMap("SCRIPTALIASES", scriptAliases)
io.write("\nexport const SCRIPTLISTED = ")
writeString(encodeRanges(canonical(listed)), "")
io.write("\n")
writeRangeMap("SCRIPTEXTRAS", extras)
writeRangeMap("PROPERTIES", properties)
writeNameMap("PROPERTYALIASES", propertyAliases)
writeNameMap("BREAKNAMES", breakNames)
for _, entry in ipairs(BREAKS) do
    local name = string.upper(loose(entry.long))
    writeRangeMap(name, breaks[entry.long])
    writeNameMap(name .. "ALIASES", breakValueAliases[entry.long])
end
io.write("\nexport const FOLDS = ")
writeString(encodeFolds(), "")
io.write("\n")
