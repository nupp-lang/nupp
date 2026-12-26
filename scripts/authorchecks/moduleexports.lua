-- Only modules with a documented reason to preserve their value may still
-- return one. Scan the selected revision, including unchanged files.
local change = dofile("scripts/authorchecks/change.lua")
local M = {}
local inventory = "specs/design/direct-module-export-inventory.md"

-- Whether a `return` in the first column ends the file. Nothing else that opens
-- a column follows the module's value but the end of its own table.
local function returnsValue(text)
    local tail
    for rest in ("\n" .. (text or "")):gmatch("\nreturn ()") do
        tail = text:sub(rest - 1)
    end
    return tail ~= nil and not tail:find("\n[%w@%-]")
end

function M.check(c, ctx)
    local text = c.head(inventory)
    if not text then
        return {problems = {"Missing " .. inventory}}
    end
    local retained = {}
    for line in text:gmatch("[^\n]+") do
        local path = line:match("^%- `(src/[^`]+%.nupp)` — retained, .+")
        if path then
            retained[path] = true
        end
    end

    -- Git exits 1 when the last returned value disappears.
    local paths, ok, stopped = change.grep(c, ctx.run, "-l -e '^return '", "src || test $? = 1")
    if stopped or not ok then
        return {problems = {"Could not scan src for assembled exports"}}
    end
    local problems = {}
    for path in paths:gmatch("[^\n]+") do
        local returned = path:find("%.nupp$") and returnsValue(c.head(path))
        -- Otherwise the word opens a line of prose or of an example.
        if returned and not retained[path] then
            problems[#problems + 1] = path .. " returns its module value without a retained entry in " .. inventory
        end
        if returned then
            retained[path] = nil
        end
    end
    for path in pairs(retained) do
        problems[#problems + 1] = inventory .. " still lists " .. path .. " after its returned value was removed"
    end
    table.sort(problems)

    return {problems = problems}
end

return M
