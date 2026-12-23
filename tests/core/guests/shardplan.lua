-- The deal by recorded time the runner and CI's suite legs share, beside this
-- file's directory two levels up.
local regex = require("regex")
local HEREPATTERN = regex.compile([[(?s)^@(.*)[/\\][^/\\]*$]])
local KINDPATTERN = regex.compile([[^([A-Za-z]+):]])

local here = HEREPATTERN:find(debug.getinfo(1, "S").source)?.:get(1) or "."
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

-- The ids part `part` of `parts` holds, as a set: the selections of an
-- acceptance run, `guest:NAME` and `unit:NAME`, dealt by what each cost in
-- `cost`, in seconds. Every part must deal the same ids by the same costs, or
-- a selection can be in two parts or in none. Guests are selected one after
-- another and units run `jobs` at once, so a unit weighs that much less. One
-- with no recorded cost weighs the mean of its kind: a few guests hold most of
-- the cost, so the median would say next to nothing about the unmeasured ones.
local function slice(ids, cost, jobs, part, parts)
    local sum, count = {}, {}
    for _, id in ipairs(ids) do
        local kind = KINDPATTERN:find(id)?.:get(1)
        sum[kind], count[kind] = (sum[kind] or 0) + (cost[id] or 0), (count[kind] or 0) + (cost[id] and 1 or 0)
    end
    local items = {}
    for index, id in ipairs(ids) do
        local kind = KINDPATTERN:find(id)?.:get(1)
        local seconds = math.max(1, cost[id] or sum[kind] / math.max(1, count[kind]))
        items[index] = {name = id, cost = kind == "unit" and seconds / jobs or seconds}
    end
    local held = {}
    for id, bin in pairs((deal.deal(items, parts))) do
        held[id] = bin == part or nil
    end

    return held
end

return {plan = plan, slice = slice}
