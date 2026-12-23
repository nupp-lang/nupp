-- The recorded answers of the runtime's units, which
-- `peunitstest/unitsAnswerAsRecorded` holds every unit to: what each
-- run of a unit answered, the calls it made and the memory it changed.
--
-- The record is gzipped text. After its first line, each unit is a line
-- `unit NAME BY`, where BY is the lowering the answers are of, and then each
-- distinct answer of its runs: a line `runs KEY,KEY`, or `long KEY,KEY` for
-- runs that ended only within the longer budget, and the lines of the answer,
-- or the one line `unended` for runs that reach no end.
local bytes = require("bytes")
local compression = require("nupp.compression")
local io2 = require("io")
local hash = require("nupp.compiler.hash")

local regex = require("regex")
local NAMEPATTERN = regex.compile([=[^unit ([^[:space:]]+) ([^[:space:]]+)$]=])
local KINDPATTERN = regex.compile([[(?s)^([a-z]+) (.+)$]])
local KEYPATTERN = regex.compile([[[^,]+]])
local LINEPATTERN = regex.compile([[(?s)(.*?)\n]])
local M = {}

local FORMAT = "unit answers 1"
local LINES = 4

-- What a run that reaches no end is recorded as.
M.UNENDED = "unended"

-- The streams are used because a Lua caller cannot select an overload of the
-- whole-value `compress` and `decompress`.
local function unpacked(packed)
    local reader = compression.compress("gzip"):reader(io2.Reader.of(packed))
    local buffer = bytes.Buffer.create()
    local destination = buffer:writer()
    assert(reader:transferto(destination))
    reader:close()
    destination:close()
    local text = buffer:tostring()
    buffer:close()

    return text
end

local function packed(text)
    local buffer = bytes.Buffer.create()
    local writer = compression.compress("gzip"):writer(buffer:writer(), {gzip = {level = 9}})
    assert(writer:write(text))
    assert(writer:finish())
    local out = buffer:tostring()
    buffer:close()

    return out
end

-- The length past which the calls or the memory of an answer are cut: a run
-- that loops over the image makes thousands of calls.
local LONG = 600

-- `line`, whose items each hold one `mark`, whole where it is short, and
-- otherwise its first items, how many there are and the digest of all.
local function cut(line, mark)
    if #line <= LONG then
        return line
    end
    local at = LONG
    while at > 1 and line:byte(at) ~= 32 do
        at = at - 1
    end
    at = at > 1 and at or LONG + 1
    local _, count = line:gsub(mark, "")

    return ("%s ...(%d in all, sha256 %s)"):format(line:sub(1, at - 1), count, hash.sha256(line):sub(1, 16))
end

-- The answer of a run, as it is recorded and compared: its status, result,
-- calls and memory, each a line.
function M.answer(status, result, calls, memory)
    return table.concat({"status " .. status, "result " .. result, cut(calls, "%("), cut(memory, "=")}, "\n")
end

-- The units recorded at `path`, by name: `{by, runs, long}`, where `runs` has
-- the answer of each run by its key and `long` the keys of the long ones.
function M.read(path)
    local file = assert(io.open(path, "rb"))
    local text = unpacked(file:read("*a"))
    file:close()
    local lines = text:gmatch("([^\n]*)\n")
    assert(lines() == FORMAT, path .. " is not a record of unit answers")
    local units, unit = {}, nil
    for line in lines do
        local namematch = NAMEPATTERN:find(line)
        local name, by = namematch?.:get(1), namematch?.:get(2)
        if name then
            assert(units[name] == nil, path .. " records " .. name .. " twice")
            unit = {by = by, runs = {}, long = {}}
            units[name] = unit
        else
            local kindmatch = KINDPATTERN:find(line)
            local kind, keys = kindmatch?.:get(1), kindmatch?.:get(2)
            assert(kind == "runs" or kind == "long", path .. " has an unknown line: " .. line)
            local answer = assert(lines(), path .. " is cut short")
            if answer ~= M.UNENDED then
                local parts = {answer}
                for index = 2, LINES do
                    parts[index] = assert(lines(), path .. " is cut short")
                end
                answer = table.concat(parts, "\n")
            end
            for keymatch in KEYPATTERN:each(keys) do
                local key = keymatch.text
                assert(unit.runs[key] == nil, path .. " records a run twice: " .. key)
                unit.runs[key] = answer
                unit.long[key] = kind == "long" or nil
            end
        end
    end

    return units
end

-- Writes `units`, as `read` answers them, to `path`.
function M.write(path, units)
    local names, out = {}, {FORMAT}
    for name in pairs(units) do
        names[#names + 1] = name
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local unit = units[name]
        out[#out + 1] = "unit " .. name .. " " .. unit.by
        local keys, answers, at = {}, {}, {}
        for key in pairs(unit.runs) do
            keys[#keys + 1] = key
        end
        table.sort(keys)
        for _, key in ipairs(keys) do
            local kind = unit.long[key] and "long " or "runs "
            local answer = kind .. unit.runs[key]
            if at[answer] == nil then
                answers[#answers + 1] = {kind = kind, text = unit.runs[key], keys = {}}
                at[answer] = answers[#answers]
            end
            table.insert(at[answer].keys, key)
        end
        for _, answer in ipairs(answers) do
            out[#out + 1] = answer.kind .. table.concat(answer.keys, ",")
            out[#out + 1] = answer.text
        end
    end
    local file = assert(io.open(path, "wb"))
    file:write(packed(table.concat(out, "\n") .. "\n"))
    file:close()
end

local PARTS = {"the status", "the result", "the calls", "the writes"}

-- What a run did, for a failure: its status, result and calls, and where it
-- first differs from `other`, what it is compared with: the part, and that
-- part of this answer from the call or byte that differs.
function M.describe(answer, other)
    if answer == M.UNENDED then
        return "reaches no end"
    end
    local mine, theirs = {}, {}
    for partmatch in LINEPATTERN:each(answer .. "\n") do
        local part = partmatch:get(1)
        mine[#mine + 1] = part
    end
    for partmatch2 in LINEPATTERN:each(other .. "\n") do
        local part = partmatch2:get(1)
        theirs[#theirs + 1] = part
    end
    local out = table.concat(mine, "; ", 1, 3)
    for index, name in ipairs(PARTS) do
        local a, b = mine[index], theirs[index]
        if b ~= nil and a ~= b then
            local at = 1
            while at <= #a and a:byte(at) == b:byte(at) do
                at = at + 1
            end
            while at > 1 and a:sub(at - 1, at - 1) ~= " " do
                at = at - 1
            end
            local rest = a:sub(at, at + 119)

            return ("%s; differs in %s at: %s"):format(out, name, rest == "" and "(ends)" or rest)
        end
    end

    return out
end

return M
