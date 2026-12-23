-- The review check belongs to merge candidates. A PR head gets its status
-- from the review or author verification for that exact head.
local regex = require("regex")
local NONSPACEPATTERN = regex.compile([=[[^[:space:]]]=])
local LINEPATTERN = regex.compile([[\n([^\n]*)]])
local KEYPATTERN = regex.compile([[^([^[:space:]:]+):]])
local SCRIPTPATTERN = regex.compile([[(?s)^(.*)test-lens-gate\.lua$]])

local validator = {}

function validator.mergeGroupOnly(workflow)
    local text = "\n" .. workflow:replace("\r\n", "\n")
    local at = text:index("\non:\n  merge_group:\n")
    local ending = at and at + 20 - 1
    if not ending or not NONSPACEPATTERN:test(text:sub(ending + 1, ending + 1)) then
        return false
    end

    local triggers = 0
    for linematch in LINEPATTERN:each(text) do
        local line = linematch:get(1)
        local key = KEYPATTERN:find(line)?.:get(1)
        if key == "on" or key == '"on"' or key == "'on'" or key == "true" then
            triggers = triggers + 1
        end
    end

    return triggers == 1
end

local script = arg and type(arg[0]) == "string" and SCRIPTPATTERN:find(arg[0])?.:get(1)
if script then
    local file = assert(io.open(script .. "../workflows/lens-gate.yml", "rb"))
    local workflow = file:read("*a")
    file:close()
    assert(validator.mergeGroupOnly(workflow), "the lens gate must run only in the merge queue")
end

return validator
