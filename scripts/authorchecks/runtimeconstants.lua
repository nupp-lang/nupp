-- The runtime core's generated C (nupp.compiler.cemit) has only the module constants
-- written as one number, and the type check accepts any. This finds the others before a
-- build does, whichever compiler the checkout has.
local change = dofile("scripts/authorchecks/change.lua")
local M = {}

-- Libraries written in Nupp beside the runtime, which its C leaves out.
local LEFT_OUT = {["src/nupp/runtime/core/sqlitecodec.nupp"] = true}

-- Whether the C needs nothing of `value`, a constant's text after its `=`, or can write
-- it: one number, or what no emitted function reads as a number.
local function written(value)
    return value:match("^0[xX]%x+[UuLl]*$") ~= nil
        or value:match("^%d[%w.]*$") ~= nil
        or value:match("^%d[%d.]*[eE][+-]%d+$") ~= nil
        or value:match("^[\"'{]") ~= nil
        or value:match("^%[=*%[") ~= nil
        or value:match("^require%(") ~= nil
        or value == "true"
        or value == "false"
end

local function valueAt(c, path, line, text)
    local value = text:match("=%s*(.-)%s*$")
    if value == "" then
        value = (change.lines(c.head(path) or "")[line + 1] or ""):match("^%s*(.-)%s*$")
    end

    return value and (value:gsub("%s+%-%-.*$", ""))
end

function M.check(c, ctx)
    local paths = "src/nupp/runtime/core src/nupp/runtime/vm || test $? = 1"
    local found, ok, stopped = change.grep(c, ctx.run, "-n -E '^(export )?const .*='", paths)
    if stopped or not ok then
        return {problems = {"Could not scan the runtime core for constants"}}
    end
    local problems = {}
    for entry in found:gmatch("[^\n]+") do
        local path, line, text = entry:match("^([^:]+):(%d+):(.*)$")
        local value = path and not LEFT_OUT[path] and valueAt(c, path, tonumber(line), text)
        if value and not written(value) then
            problems[
                #problems + 1
            ] = (
                "%s:%s: write constant %s as one number; the runtime's C has no other"
            ):format(path, line, text:match("const%s+([%w_]+)") or "?")
        end
    end

    return {problems = problems}
end

return M
