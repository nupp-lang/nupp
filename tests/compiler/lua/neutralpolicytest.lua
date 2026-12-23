local policy = require("nupp.compiler.neutralpolicy")

local M = {}

function M.everyAuditedBoundaryHasAnExplicitNeutralPolicy()
    for _, name in ipairs(policy.required) do
        local decision = policy[name]
        assert(type(decision) == "string" and decision ~= "", name .. " has no neutral policy")
        assert(
            decision:has("reduce") or decision:has("preserve") or decision:has("reject"),
            name .. " has no boundary decision"
        )
    end
end

return M
