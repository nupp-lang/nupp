-- Deals tests into bins by recorded time: the one implementation the runner's
-- case slices, the guest shards and CI's suite legs share.
--
-- Longest first into the emptiest bin, the usual makespan heuristic. Ties go
-- to the lower bin, and items of equal cost go in name order, so every caller
-- that deals the same items gets the same bins.
local regex = require("regex")
local NAMEPATTERN = regex.compile([=[^time ([^[:space:]]+) ([^[:space:]]+)$]=])
local NAMEPATTERN2 = regex.compile([=[^name ([^[:space:]]+)$]=])

local M = {}

--- A copy of `items`, each `{name = string, cost = number}`, in the order the
--- deal places them: costliest first, equal costs in name order.
function M.longestFirst(items)
    local order = {}
    for index, item in ipairs(items) do
        order[index] = item
    end
    table.sort(order, function(a, b)
        if a.cost ~= b.cost then
            return a.cost > b.cost
        end

        return a.name < b.name
    end)

    return order
end

--- Deals `items`, each `{name = string, cost = number}`, into `count` bins.
--- `loads`, when given, holds each bin's starting load, indexed 1 to `count`,
--- and is updated in place. Returns `where`, each name's bin from 1 to
--- `count`; `loads`; and `order`, the items longest first.
function M.deal(items, count, loads)
    loads = loads or {}
    for bin = 1, count do
        loads[bin] = loads[bin] or 0
    end
    local order = M.longestFirst(items)
    local where = {}
    for _, item in ipairs(order) do
        local into = 1
        for bin = 2, count do
            if loads[bin] < loads[into] then
                into = bin
            end
        end
        loads[into] = loads[into] + item.cost
        where[item.name] = into
    end

    return where, loads, order
end

-- CI's suite legs (`.github/scripts/run-suite-shard.sh`) run this file:
--
--   nupp run tests/deal.lua SHARD SHARDS UNIT < LINES
--
-- Each input line is `time NAME MS` or `name NAME`. It prints the names
-- shard SHARD of SHARDS holds, one per line, and a summary on stderr. A name
-- with no recorded time costs the median recorded time, or a second when
-- none is recorded.

--- The names shard `shard` of `shards` holds, in input order, from those
--- lines, and the summary line for stderr. With "all", prefix each name
--- with its shard number so one local worker can run the entire deal.
function M.shard(lines, shard, shards, unit)
    local known, names = {}, {}
    for _, line in ipairs(lines) do
        line = line:cutsuffix("\r")
        local namematch = NAMEPATTERN:find(line)
        local name, ms = namematch?.:get(1), namematch?.:get(2)
        if name and (tonumber(ms) or 0) > 0 then
            known[name] = tonumber(ms)
        else
            name = NAMEPATTERN2:find(line)?.:get(1)
            if name then
                names[#names + 1] = name
            end
        end
    end
    local measured = {}
    for _, name in ipairs(names) do
        if known[name] then
            measured[#measured + 1] = known[name]
        end
    end
    table.sort(measured)
    local median = #measured > 0 and measured[math.floor((#measured + 1) / 2)] or 1000
    local items, sum = {}, 0
    for _, name in ipairs(names) do
        local cost = known[name] or median
        items[#items + 1] = {name = name, cost = cost}
        sum = sum + cost
    end
    local where, loads = M.deal(items, shards)
    local mine = {}
    for _, name in ipairs(names) do
        if shard == "all" then
            mine[#mine + 1] = ("%d %s"):format(where[name], name)
        elseif where[name] == shard then
            mine[#mine + 1] = name
        end
    end
    if shard == "all" then
        return mine, ("dealt %d %ss into %d shards"):format(#names, unit, shards)
    end
    local summary = (
        "shard %d of %d: about %.0f of %.0f %s-seconds (%d/%d %ss measured)"
    ):format(shard, shards, (loads[shard] or 0) / 1000, sum / 1000, unit, #measured, #names, unit)

    return mine, summary
end

if arg and arg[0] and arg[0]:endswith("deal.lua") then
    local shard, shards = tonumber(arg[1]), tonumber(arg[2])
    if arg[1] == "all" then
        shard = "all"
    end
    if not shards or shards < 1 or (shard ~= "all" and (not shard or shard < 1 or shard > shards)) then
        io.stderr:write("usage: nupp run tests/deal.lua SHARD SHARDS UNIT < LINES\n")
        os.exit(2)
    end
    local lines = {}
    for line in io.stdin:lines() do
        lines[#lines + 1] = line
    end
    local mine, summary = M.shard(lines, shard, shards, arg[3] or "suite")
    for _, name in ipairs(mine) do
        io.stdout:write(name, "\n")
    end
    io.stderr:write(summary, "\n")
end

return M
