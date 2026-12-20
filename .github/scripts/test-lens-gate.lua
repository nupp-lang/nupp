-- The review check belongs to merge candidates. A PR head gets its status
-- from the review or author verification for that exact head.
local validator = {}

function validator.mergeGroupOnly(workflow)
    local text = "\n" .. workflow:gsub("\r\n", "\n")
    local _, ending = text:find("\non:\n  merge_group:\n", 1, true)
    if not ending or not text:sub(ending + 1, ending + 1):match("%S") then
        return false
    end

    local triggers = 0
    for line in text:gmatch("\n([^\n]*)") do
        local key = line:match("^([^%s:]+):")
        if key == "on" or key == '"on"' or key == "'on'" or key == "true" then
            triggers = triggers + 1
        end
    end

    return triggers == 1
end

local script = arg and type(arg[0]) == "string" and arg[0]:match("^(.*)test%-lens%-gate%.lua$")
if script then
    local file = assert(io.open(script .. "../workflows/lens-gate.yml", "rb"))
    local workflow = file:read("*a")
    file:close()
    assert(validator.mergeGroupOnly(workflow), "the lens gate must run only in the merge queue")
end

return validator
