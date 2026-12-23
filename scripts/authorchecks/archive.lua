-- Normalize relocated links only where the Markdown parser identifies a link.
local regex = require("regex")
local SPACEPATTERN = regex.compile([=[[[:space:]]$]=])
local ADDRESSATPATTERN = regex.compile([=[\]\([[:space:]]*$]=])
local FIRSTPATTERN = regex.compile(
    [[<link sourcepos="([0-9]+):([0-9]+)-([0-9]+):([0-9]+)" destination="([^"]*)" title="([^"]*)"]]
)

local change = dofile("scripts/authorchecks/change.lua")
local M = {}

local entities = {amp = "&", lt = "<", gt = ">", quot = '"', apos = "'"}

local function addressAt(link, target, title)
    if link:sub(1, 1) ~= "[" or link:sub(-1) ~= ")" then
        return nil
    end
    local body = link:sub(1, -2):trimend()
    local titled = false
    for _, quoted in ipairs({'"' .. title .. '"', "'" .. title .. "'", "(" .. title .. ")"}) do
        if body:sub(-#quoted) == quoted then
            local prefix = body:sub(1, -#quoted - 1)
            if SPACEPATTERN:test(prefix) then
                body, titled = prefix:trimend(), true
                break
            end
        end
    end
    if title ~= "" and not titled then
        return nil
    end
    local angle = "<" .. target .. ">"
    local bracketed = body:sub(-#angle) == angle
    local raw = bracketed and angle or target
    local prefix = #body - #raw
    if body:sub(prefix + 1) == raw and ADDRESSATPATTERN:test(body:sub(1, prefix)) then
        return prefix + (bracketed and 2 or 1)
    end
end

local function addresses(lines, xml, destination)
    local edits = {}
    for firstmatch in FIRSTPATTERN:each(xml) do
        local first, start, last, finish, escaped, title = firstmatch:get(
            1
        ), firstmatch:get(2), firstmatch:get(3), firstmatch:get(4), firstmatch:get(5), firstmatch:get(6)
        local line, from, to = tonumber(first), tonumber(start), tonumber(finish)
        if first == last and lines[line] and from >= 1 and from <= to and to <= #lines[line] then
            local link = lines[line]:sub(from, to)
            local target = escaped:gsub("&(%a+);", entities)
            local startAt = addressAt(link, target, (title:gsub("&(%a+);", entities)))
            if startAt then
                local key = destination(target)
                if key then
                    edits[line] = edits[line] or {}
                    local begin = from + startAt - 1
                    edits[line][#edits[line] + 1] = {first = begin, last = begin + #target - 1, key = key}
                end
            end
        end
    end
    local out = {}
    for line, source in ipairs(lines) do
        local parts, at = {}, 1
        for _, edit in ipairs(edits[line] or {}) do
            if edit.first < at then
                error("overlapping Markdown link positions")
            end
            parts[#parts + 1] = (source:sub(at, edit.first - 1):replace("\0", "\0\0"))
            parts[#parts + 1] = "\0L" .. #edit.key .. ":" .. edit.key
            at = edit.last + 1
        end
        parts[#parts + 1] = (source:sub(at):replace("\0", "\0\0"))
        out[line] = table.concat(parts)
    end

    return out
end

--- A per-check reader for the pinned Markdown parser. Only archive comparisons
--- use it. Every parsed document keeps its original line numbers.
function M.reader(ctx)
    local parser
    return function(lines, destination)
        if not parser then
            -- A cold runner may have to download and build cmark first.
            local prefix, ok = ctx.provision("sh scripts/toolchain cmark", 45)
            assert(ok, "cannot provision the Markdown parser for a spec archive")
            parser = change.quote(prefix:trimend() .. "/bin/cmark-gfm")
        end
        local name = os.tmpname()
        local source = assert(io.open(name, "wb"))
        assert(source:write(table.concat(lines, "\n")))
        source:close()
        local xml, ok = ctx.run(parser .. " --to xml --sourcepos " .. change.quote(name))
        os.remove(name)
        assert(ok, "cannot parse Markdown for a spec archive")

        return addresses(lines, xml, destination)
    end
end

return M
