-- The little of Markdown the author checks read: fences, headings and their
-- anchors, links, code spans, and a list form spec's task items.

local regex = require("regex")
local RUNPATTERN = regex.compile([[^ *(```+)]])
local RUNPATTERN2 = regex.compile([[^ *(~~~+)]])
local STRIPPATTERN = regex.compile([[^ *$]])
local STRIPPATTERN2 = regex.compile([[^ *]])
local INDENTPATTERN = regex.compile([[(?s)^( *)(```+)(.*)$]])
local INDENTPATTERN2 = regex.compile([[(?s)^( *)(~~~+)(.*)$]])
local HEADINGPATTERN = regex.compile([=[(?s)^#+[[:space:]]+(.*?)[[:space:]]*#*[[:space:]]*$]=])
local SPANPATTERN = regex.compile([[`([^`]+)`]])
local PLAINPATTERN = regex.compile([[`[^`]*`]])
local TARGETPATTERN = regex.compile([[\]\(<?([^[:space:])>]+)>?[^)]*\)]])
local INDENTPATTERN3 = regex.compile([=[^([[:space:]]*)- \[([Xx ])\] `([^`]+)`]=])
local DEPTHPATTERN = regex.compile([=[^([[:space:]]*)]=])
local NONSPACEPATTERN = regex.compile([=[[^[:space:]]]=])

local M = {}

--- Each line of `lines` with whether it sits in a fenced block, as a list of
--- booleans. A fence closes on a run of its character at least as long, as
--- CommonMark says.
function M.fenced(lines)
    local inside, char, length = {}, nil, 0
    for n, line in ipairs(lines) do
        local run = RUNPATTERN:find(line)?.:get(1) or RUNPATTERN2:find(line)?.:get(1)
        if char == nil and run then
            char, length = run:sub(1, 1), #run
            inside[n] = true
        elseif char ~= nil then
            inside[n] = true
            local close = line:match("^ *(" .. (char == "`" and "`" or "~") .. "+) *$")
            if close and #close >= length then
                char = nil
            end
        else
            inside[n] = false
        end
    end

    return inside
end

--- The fenced blocks of `lines`, by the rules `fenced` follows: each has
--- `line` (its opening fence), `last` (its closing fence, or the last line),
--- `info` (what follows the opening run) and `body`, its lines with the
--- fence's indent taken off.
function M.blocks(lines)
    local out, open = {}, nil
    for n, line in ipairs(lines) do
        if open then
            local close = line:match("^ *(" .. (open.char == "`" and "`" or "~") .. "+) *$")
            if close and #close >= open.length then
                open.last = n
                out[#out + 1] = open
                open = nil
            else
                local strip = STRIPPATTERN:test(line:sub(1, open.indent)) and open.indent
                    or #STRIPPATTERN2:find(line)?.text
                open.body[#open.body + 1] = line:sub(strip + 1)
            end
        else
            local indentmatch = INDENTPATTERN:find(line)
            local indent, run, info = indentmatch?.:get(1), indentmatch?.:get(2), indentmatch?.:get(3)
            if not run then
                local indentmatch2 = INDENTPATTERN2:find(line)
                indent, run, info = indentmatch2?.:get(1), indentmatch2?.:get(2), indentmatch2?.:get(3)
            end
            if run then
                open = {line = n, info = info, body = {}, char = run:sub(1, 1), length = #run, indent = #indent}
            end
        end
    end
    if open then
        open.last = #lines
        out[#out + 1] = open
    end

    return out
end

--- GitHub's anchor for heading text: lower case, punctuation dropped, each
--- space a hyphen. Bytes past ASCII stay, as GitHub keeps letters.
function M.slug(text)
    text = text:gsub("%[([^%]]*)%]%b()", "%1"):replace("`", "")
    text = text:lower():gsub("[^%w%-_ \128-\255]", "")

    return (text:replace(" ", "-"))
end

--- The anchors of `lines`: each heading's slug, numbered on a repeat as
--- GitHub numbers them, and each `id` or `name` an HTML tag gives.
function M.anchors(lines)
    local set, seen = {}, {}
    local fenced = M.fenced(lines)
    for n, line in ipairs(lines) do
        if not fenced[n] then
            local heading = HEADINGPATTERN:find(line)?.:get(1)
            if heading then
                local slug = M.slug(heading)
                local count = seen[slug]
                set[count and slug .. "-" .. count or slug] = true
                seen[slug] = (count or 0) + 1
            end
            for _, attribute in ipairs({"id", "name"}) do
                for id in line:gmatch("<a%s[^>]-" .. attribute .. '="([^"]+)"') do
                    set[id] = true
                end
            end
        end
    end

    return set
end

--- The code spans of `line`, without their backticks.
function M.spans(line)
    local out = {}
    for spanmatch in SPANPATTERN:each(line) do
        local span = spanmatch:get(1)
        out[#out + 1] = span
    end

    return out
end

--- The targets of the inline links of `line`, outside code spans.
function M.links(line)
    local out = {}
    local plain = PLAINPATTERN:replace(line, "")
    for targetmatch in TARGETPATTERN:each(plain) do
        local target = targetmatch:get(1)
        out[#out + 1] = target
    end

    return out
end

--- The task items of list form spec `lines`: each `slug`, its `line`, its
--- `ticked` box, its `indent`, and `block`, the text of its item line and
--- every deeper line under it.
function M.tasks(lines)
    local out = {}
    local fenced = M.fenced(lines)
    for n, line in ipairs(lines) do
        local indentmatch3 = INDENTPATTERN3:find(line)
        local indent, box, slug = indentmatch3?.:get(1), indentmatch3?.:get(2), indentmatch3?.:get(3)
        if indent and not fenced[n] then
            local block = {line}
            local stop = n
            for k = n + 1, #lines do
                local next = lines[k]
                local depth = #(DEPTHPATTERN:find(next)?.:get(1))
                if NONSPACEPATTERN:test(next) and depth <= #indent then
                    break
                end
                block[#block + 1] = next
                stop = k
            end
            while #block > 1 and not NONSPACEPATTERN:test(block[#block]) do
                block[#block] = nil
                stop = stop - 1
            end
            out[
                #out + 1
            ] = {
                slug = slug,
                line = n,
                last = stop,
                ticked = box ~= " ",
                indent = #indent,
                block = table.concat(block, "\n"),
            }
        end
    end

    return out
end

return M
