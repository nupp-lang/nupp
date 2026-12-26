-- Only modules with a documented reason to preserve their value may still
-- assemble an export. Scan the selected revision, including unchanged files.
local change = dofile("scripts/authorchecks/change.lua")
local M = {}
local inventory = "specs/design/direct-module-export-inventory.md"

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

    -- Git exits 1 when the last assembled export disappears.
    local paths, ok, stopped = change.grep(c, ctx.run, "-l -e '^export ='", "src || test $? = 1")
    if stopped or not ok then
        return {problems = {"Could not scan src for assembled exports"}}
    end
    local problems = {}
    for path in paths:gmatch("[^\n]+") do
        if not retained[path] then
            problems[#problems + 1] = path .. " uses export = without a retained entry in " .. inventory
        end
        retained[path] = nil
    end
    for path in pairs(retained) do
        problems[#problems + 1] = inventory .. " still lists " .. path .. " after its assembled export was removed"
    end
    table.sort(problems)

    return {problems = problems}
end

return M
