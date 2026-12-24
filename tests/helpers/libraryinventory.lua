-- Overloads can contribute several declarations to one public path.
-- Globals and ambient types live on the builtin index.
local function collect(paths, items)
    for _, item in ipairs(items) do
        local callable = item.kind == "function" or item.isFunction or item.isMetamethod
        if callable or not paths[item.path] then
            paths[item.path] = {kind = callable and "operation" or "value", item = item}
        end
        if item.members then
            collect(paths, item.members)
        end
    end
end

local function inventory(text)
    local decisions = {}
    for row in text:gmatch("[^\r\n]+") do
        local owner, decision, calls, values = row:match("^| ([^|]+) | (%a+) | ([^|]*) | ([^|]*) |$")
        if decision == "Keep" or decision == "Change" or decision == "Retire" then
            local prefix = owner == "Global" and "" or assert(owner:match("^`([^`]+)`$"), owner) .. "."
            for kind, entries in pairs({operation = calls, value = values}) do
                for name in entries:gmatch("`([^`]+)`") do
                    local path = prefix .. name
                    assert(not decisions[path], "duplicate library entry " .. path)
                    decisions[path] = decision == "Retire" and "retired" or kind
                end
            end
        end
    end

    return decisions
end

return function(text, modules, builtin)
    local public = {}
    for _, module in ipairs(modules) do
        collect(public, module.items)
    end
    collect(public, builtin.globalItems)
    collect(public, builtin.typeItems)

    local decisions = inventory(text)
    local differences = {}
    for path, expected in pairs(decisions) do
        local kind = public[path] and public[path].kind
        if expected ~= "retired" and kind ~= expected then
            differences[#differences + 1] = path .. " needs " .. expected .. ", got " .. (kind or "no entry")
        end
    end
    for path in pairs(public) do
        if not decisions[path] then
            differences[#differences + 1] = "missing from inventory: " .. path
        end
    end
    table.sort(differences)
    assert(#differences == 0, table.concat(differences, "\n"))

    local reducer = public["simd.reducer"].item
    assert(reducer.signature:find("table.Array.Scalar<T>", 1, true), "the reducer table lost the public witness type")
    assert(not reducer.signature:find("StorageWitness", 1, true), "private witness name in the reducer table")
    local species = public["simd.species"].item
    assert(#species.forms == 2, "both species constructors must be documented")
    for _, form in ipairs(species.forms) do
        assert(form.signature:find("table.Array.Scalar<T>", 1, true), form.signature)
        assert(form.params[1].type == "table.Array.Scalar<T>", form.params[1].type)
    end
end
