-- The little of Markdown the author checks read: fences, headings and their
-- anchors, links, code spans, and a list form spec's task items.

local M = {}

--- Each line of `lines` with whether it sits in a fenced block, as a list of
--- booleans. A fence closes on a run of its character at least as long, as
--- CommonMark says.
function M.fenced(lines)
    local inside, char, length = {}, nil, 0
    for n, line in ipairs(lines) do
        local run = line:match("^ *(```+)") or line:match("^ *(~~~+)")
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
                local strip = line:sub(1, open.indent):match("^ *$") and open.indent or #line:match("^ *")
                open.body[#open.body + 1] = line:sub(strip + 1)
            end
        else
            local indent, run, info = line:match("^( *)(```+)(.*)$")
            if not run then
                indent, run, info = line:match("^( *)(~~~+)(.*)$")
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
    text = text:gsub("%[([^%]]*)%]%b()", "%1"):gsub("`", "")
    text = text:lower():gsub("[^%w%-_ \128-\255]", "")

    return (text:gsub(" ", "-"))
end

--- The anchors of `lines`: each heading's slug, numbered on a repeat as
--- GitHub numbers them, and each `id` or `name` an HTML tag gives.
function M.anchors(lines)
    local set, seen = {}, {}
    local fenced = M.fenced(lines)
    for n, line in ipairs(lines) do
        if not fenced[n] then
            local heading = line:match("^#+%s+(.-)%s*#*%s*$")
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
    for span in line:gmatch("`([^`]+)`") do
        out[#out + 1] = span
    end

    return out
end

--- The targets of the inline links of `line`, outside code spans.
function M.links(line)
    local out = {}
    local plain = line:gsub("`[^`]*`", "")
    for target in plain:gmatch("%]%(<?([^%s%)>]+)>?[^%)]*%)") do
        out[#out + 1] = target
    end

    return out
end

--- Rewrites inline link targets while preserving their labels, titles and code spans.
function M.mapLinks(line, rewrite)
    local first, parts = 1, {}

    local function append(last)
        local part = line:sub(first, last):gsub("(%]%(<?)([^%s%)>]+)(>?[^%)]*%))", function(open, target, close)
            return open .. rewrite(target) .. close
        end)
        parts[#parts + 1] = part
    end

    for start, stop in line:gmatch("()`[^`]*`()") do
        append(start - 1)
        parts[#parts + 1] = line:sub(start, stop - 1)
        first = stop
    end
    append(#line)

    return table.concat(parts)
end

--- The task items of list form spec `lines`: each `slug`, its `line`, its
--- `ticked` box, its `indent`, and `block`, the text of its item line and
--- every deeper line under it.
function M.tasks(lines)
    local out = {}
    local fenced = M.fenced(lines)
    for n, line in ipairs(lines) do
        local indent, box, slug = line:match("^(%s*)%- %[([ xX])%] `([^`]+)`")
        if indent and not fenced[n] then
            local block = {line}
            local stop = n
            for k = n + 1, #lines do
                local next = lines[k]
                local depth = #(next:match("^(%s*)"))
                if next:match("%S") and depth <= #indent then
                    break
                end
                block[#block + 1] = next
                stop = k
            end
            while #block > 1 and not block[#block]:match("%S") do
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
