-- What a program's graphs hold, for a suite to hold to literal numbers.
local M = {}

-- The graphs of the functions module `module` of `complete` declares, by
-- name.
function M.named(complete, module)
    local out = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == module then
            out[owner.name] = complete.graphs[index]
        end
    end

    return out
end

-- How many of graph `g`'s operations are `op`, a terminator counted by kind.
function M.count(g, op)
    local n = 0
    for _, block in ipairs(g.blocks) do
        for _, name in ipairs(block.op) do
            if name == op then
                n = n + 1
            end
        end
        if block.term and block.term.kind == op then
            n = n + 1
        end
    end

    return n
end

-- Holds each graph `expected` names to its counts: of `ops` in order, as
-- text. The failure lists every graph that differs.
function M.hold(graphs, ops, expected)
    local names, differing = {}, {}
    for name in pairs(expected) do
        names[#names + 1] = name
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local g = assert(graphs[name], name .. " is not built")
        local counts = {}
        for index, op in ipairs(ops) do
            counts[index] = op == "blocks" and #g.blocks or M.count(g, op)
        end
        local made = table.concat(counts, " ")
        if made ~= expected[name] then
            differing[#differing + 1] = ("%s = %q for %q"):format(name, made, expected[name])
        end
    end
    if #differing > 0 then
        error(table.concat(ops, " ") .. "\n" .. table.concat(differing, "\n"), 2)
    end
end

return M
