-- The deal by recorded time the runner and CI's suite legs share, beside this
-- file's directory two levels up.
local here = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$") or "."
local deal = dofile(here .. "/../../deal.lua")

local function plan(names, cost, audited, requested)
    local order, present, ordinary = {}, {}, 0
    for index, name in ipairs(names) do
        order[index] = name
        if audited[name] then
            present[name] = true
        else
            ordinary = ordinary + 1
        end
    end
    if #order == 0 then
        return {}
    end
    local hasAudits = next(present) ~= nil
    local count = math.min(requested, #order // 4, ordinary + (hasAudits and 1 or 0))
    if count < 2 then
        return {order}
    end

    local function weight(name)
        return math.max(1, cost[name] or 1)
    end

    -- Audited cases share the first shard, which also pays for each audit;
    -- the rest are dealt around that load.
    local loads, members, first, rest = {0}, {}, {}, {}
    for index = 1, count do
        members[index] = {}
    end
    for name in pairs(present) do
        loads[1] = loads[1] + (cost["audit " .. name] or 10)
    end
    for _, name in ipairs(order) do
        local item = {name = name, cost = weight(name)}
        if audited[name] then
            first[#first + 1] = item
            loads[1] = loads[1] + item.cost
        else
            rest[#rest + 1] = item
        end
    end
    for _, item in ipairs(deal.longestFirst(first)) do
        members[1][#members[1] + 1] = item.name
    end
    local where, _, sorted = deal.deal(rest, count, loads)
    for _, item in ipairs(sorted) do
        local into = members[where[item.name]]
        into[#into + 1] = item.name
    end

    return members
end

return {plan = plan}
