-- Normalize relocated links only where the Markdown parser identifies a link.
local change = dofile("scripts/authorchecks/change.lua")
local M = {}

local entities = {amp = "&", lt = "<", gt = ">", quot = '"', apos = "'"}

local function addresses(lines, xml, destination)
    local edits = {}
    for first, start, last, finish, escaped in xml:gmatch(
        '<link sourcepos="(%d+):(%d+)%-(%d+):(%d+)" destination="([^"]*)"'
    ) do
        local line, from, to = tonumber(first), tonumber(start), tonumber(finish)
        if first == last and lines[line] and from >= 1 and from <= to and to <= #lines[line] then
            local link = lines[line]:sub(from, to)
            local target = escaped:gsub("&(%a+);", entities)
            local angle = "](<" .. target .. ">)"
            local bracketed = link:sub(-#angle) == angle
            local close = bracketed and ">)" or ")"
            local suffix = bracketed and angle or "](" .. target .. ")"
            if link:sub(1, 1) == "[" and link:sub(-#suffix) == suffix then
                local key = destination(target)
                if key then
                    edits[line] = edits[line] or {}
                    local begin = to - #close - #target + 1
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
            parts[#parts + 1] = (source:sub(at, edit.first - 1):gsub("%z", "\0\0"))
            parts[#parts + 1] = "\0L" .. #edit.key .. ":" .. edit.key
            at = edit.last + 1
        end
        parts[#parts + 1] = (source:sub(at):gsub("%z", "\0\0"))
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
            local prefix, ok = ctx.run("sh scripts/toolchain cmark")
            assert(ok, "cannot provision the Markdown parser for a spec archive")
            parser = change.quote(prefix:gsub("%s+$", "") .. "/bin/cmark-gfm")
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
