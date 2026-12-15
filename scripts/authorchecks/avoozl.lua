-- The Avoozl skills' internal scripts (`graph`, `body`) at the commit
-- AGENTS.md pins, fetched once into build/avoozl/ and reused after.

local change = dofile("scripts/authorchecks/change.lua")
local M = {}

M.URL = "https://github.com/mtdowling/avoozl.git"

--- The tag and commit AGENTS.md pins, from its "pinned to tag `vX` (commit
--- `SHA`)" line, or nil.
function M.pin(text)
    return (text or ""):match("pinned to tag `([^`]+)`%s+%(commit%s+`(%x+)`%)")
end

--- The folder holding `graph` and `body`, or nil and why not. A fetch that
--- fails or runs past the check's bound is a `not run`, never a failure of
--- the change.
function M.scripts(ctx)
    local tag, commit = M.pin(change.readFile("AGENTS.md"))
    if not tag then
        return nil, "AGENTS.md pins no Avoozl tag and commit"
    end
    local dir = "build/avoozl/" .. commit
    local scripts = dir .. "/skill/scripts/internal"
    if change.readFile(dir .. "/.fetched") then
        return scripts
    end
    local q = change.quote
    local out, ok, stopped = ctx.run(
        "rm -rf " .. q(
            dir
        ) .. " && mkdir -p " .. q(
            dir
        ) .. " && git -C " .. q(
            dir
        ) .. " init -q && git -C " .. q(
            dir
        ) .. " fetch -q --depth 1 " .. q(
            M.URL
        ) .. " " .. q(
            "refs/tags/" .. tag
        ) .. " && git -C " .. q(dir) .. " checkout -q FETCH_HEAD && git -C " .. q(dir) .. " rev-parse HEAD 2>&1"
    )
    if stopped then
        return nil, "fetching Avoozl " .. tag .. " ran past the bound"
    elseif not ok then
        return nil, "cannot fetch Avoozl " .. tag .. ": " .. out:gsub("%s+$", "")
    end
    local head = out:match("(%x+)%s*$") or ""
    if head:sub(1, #commit) ~= commit then
        return nil, ("Avoozl %s is %s, not the pinned %s"):format(tag, head:sub(1, 12), commit)
    end
    local marker = io.open(dir .. "/.fetched", "wb")
    if marker then
        marker:write(head, "\n")
        marker:close()
    end

    return scripts
end

return M
