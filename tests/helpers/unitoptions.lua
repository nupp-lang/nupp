-- The options that lower a checked function as a native unit on its own,
-- outside a session of the runtime's units.
local M = {}

--- The options of `owner`, whose scope holds its module's checked tree as
--- `parsed`, with what `extra` gives. Each call reads the tree anew, so a
--- caller may change a checked fact between two.
function M.of(owner, extra)
    local scope = owner.scope
    local options = {
        modules = {[scope.name] = scope},
        checked = {
            tree = function(name)
                return name == scope.name and scope.parsed or nil
            end,
            module = function(name)
                return name == scope.name and scope or nil
            end
        }
    }
    for key, value in pairs(extra or {}) do
        options[key] = value
    end

    return options
end

return M
