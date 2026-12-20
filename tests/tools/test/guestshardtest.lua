local planner = dofile("tests/core/guests/shardplan.lua")
local deal = dofile("tests/deal.lua")

local function names(count)
    local result = {}
    for index = 1, count do
        result[index] = ("case%02d"):format(index)
    end

    return result
end

local function coverage(selected, members)
    local seen = {}
    for _, shard in ipairs(members) do
        assert(#shard > 0, "empty shard would select every case")
        for _, name in ipairs(shard) do
            assert(not seen[name], "case scheduled twice")
            seen[name] = true
        end
    end
    for _, name in ipairs(selected) do
        assert(seen[name], "case missing from shards")
        seen[name] = nil
    end
    assert(next(seen) == nil, "unrequested case scheduled")
end

local function signature(members)
    local result = {}
    for index, shard in ipairs(members) do
        result[index] = table.concat(shard, ",")
    end

    return table.concat(result, ";")
end

local function parts(ids, cost, jobs, count)
    local result = {}
    for part = 1, count do
        result[part] = planner.slice(ids, cost, jobs, part, count)
    end

    return result
end

return {
    acceptancePartsHoldEverySelectionOnce = function()
        local ids, cost = {}, {}
        for index, name in ipairs(names(30)) do
            ids[index] = (index % 3 == 0 and "unit:" or "guest:") .. name
            cost[ids[index]] = index % 4 ~= 0 and index * 10 or nil
        end
        for _, costs in ipairs({cost, {}}) do
            local seen = {}
            for _, held in ipairs(parts(ids, costs, 2, 8)) do
                assert(next(held) ~= nil, "a part with nothing to run fails its leg")
                for id in pairs(held) do
                    assert(not seen[id], "selection in two parts")
                    seen[id] = true
                end
            end
            for _, id in ipairs(ids) do
                assert(seen[id], "selection in no part")
            end
        end
    end,
    acceptancePartsAreDealtByCost = function()
        -- One guest costs as much as the rest together.
        local ids, cost = {"guest:heavy", "guest:a", "guest:b", "guest:c"}, {["guest:heavy"] = 300}
        cost["guest:a"], cost["guest:b"] = 100, 100
        cost["guest:c"] = 100
        local held = parts(ids, cost, 1, 2)
        assert(held[1]["guest:heavy"] and next(held[1], next(held[1])) == nil)
        assert(held[2]["guest:a"] and held[2]["guest:b"] and held[2]["guest:c"])
    end,
    unmeasuredSelectionsWeighTheMeanOfTheirKind = function()
        -- Guest `new` weighs (300 + 20 + 10) / 3 = 110, so it goes beside
        -- nothing else; the two units run at once weigh half their cost.
        local ids = {"guest:a", "guest:b", "guest:c", "guest:new", "unit:x", "unit:y"}
        local cost = {["guest:a"] = 300, ["guest:b"] = 20, ["guest:c"] = 10, ["unit:x"] = 100, ["unit:y"] = 100}
        local held = parts(ids, cost, 2, 3)
        assert(held[1]["guest:a"] and next(held[1], next(held[1])) == nil)
        assert(held[2]["guest:new"] and not held[2]["unit:x"] and not held[2]["unit:y"])
        assert(held[3]["unit:x"] and held[3]["unit:y"])
    end,
    missingAuditsDoNotReserveAShard = function()
        local selected = names(16)
        local members = planner.plan(selected, {["audit absent"] = 1000}, {absent = true}, 4)
        assert(#members == 4)
        coverage(selected, members)
        for _, shard in ipairs(members) do
            assert(#shard == 4)
        end
    end,
    zeroTimingsStillFillEveryShard = function()
        local selected, cost = names(16), {}
        for _, name in ipairs(selected) do
            cost[name] = 0
        end
        local members = planner.plan(selected, cost, {}, 4)
        assert(#members == 4)
        coverage(selected, members)
    end,
    auditedCasesStayTogetherWithoutEmptyPeers = function()
        local selected = names(16)
        local audited = {[selected[1]] = true, [selected[2]] = true, [selected[3]] = true}
        local members = planner.plan(selected, {["audit " .. selected[1]] = 1000}, audited, 4)
        assert(#members == 4)
        coverage(selected, members)
        local first = {}
        for _, name in ipairs(members[1]) do
            first[name] = true
        end
        for name in pairs(audited) do
            assert(first[name])
        end
    end,
    allAuditedCasesUseOneProcess = function()
        local selected, audited = names(16), {}
        for _, name in ipairs(selected) do
            audited[name] = true
        end
        local members = planner.plan(selected, {}, audited, 4)
        assert(#members == 1)
        coverage(selected, members)
    end,
    smallSelectionsStayInTheCallingProcess = function()
        local selected = names(7)
        local members = planner.plan(selected, {}, {}, 4)
        assert(#members == 1)
        coverage(selected, members)
        assert(#planner.plan({}, {}, {}, 4) == 0)
    end,
    planningIsStableAndLeavesInputsAlone = function()
        local selected = names(16)
        local original = table.concat(selected, ",")
        local cost, audited = {[selected[1]] = 100}, {absent = true}
        local a = planner.plan(selected, cost, audited, 4)
        assert(table.concat(selected, ",") == original)
        local reversed = {}
        for index = #selected, 1, -1 do
            reversed[#reversed + 1] = selected[index]
        end
        local b = planner.plan(reversed, cost, audited, 4)
        assert(signature(a) == signature(b))
        assert(cost[selected[1]] == 100 and audited.absent == true)
        coverage(selected, a)
    end,
    theDealPutsTheLongestFirstIntoTheEmptiestBin = function()
        local where, loads = deal.deal(
            {{name = "b", cost = 5}, {name = "a", cost = 5}, {name = "c", cost = 9}, {name = "d", cost = 1},},
            2
        )
        -- c fills bin 1; the tied a and b go in name order, both to bin 2 while
        -- it is lighter; then d to bin 1, the lighter.
        assert(where.c == 1 and where.a == 2 and where.b == 2 and where.d == 1)
        assert(loads[1] == 10 and loads[2] == 10)
        local started = deal.deal({{name = "x", cost = 1}}, 2, {5})
        assert(started.x == 2, "a starting load counts")
    end,
    ciLegsDealUnmeasuredNamesAtTheMedian = function()
        local lines = {
            "time slow 9000",
            "time mid 3000",
            "time quick 1000",
            "time gone 50000",
            "time zero 0",
            "name quick",
            "name slow",
            "name mid",
            "name zero\r",
            "name new",
        }
        -- new and zero cost the median of slow, mid and quick: 3000.
        local first, summary = deal.shard(lines, 1, 2, "suite")
        local second = deal.shard(lines, 2, 2, "suite")
        local all = deal.shard(lines, "all", 2, "suite")
        assert(table.concat(all, ",") == "1 quick,1 slow,2 mid,2 zero,2 new", table.concat(all, ","))
        assert(table.concat(first, ",") == "quick,slow", table.concat(first, ","))
        assert(table.concat(second, ",") == "mid,zero,new", table.concat(second, ","))
        assert(summary == "shard 1 of 2: about 10 of 19 suite-seconds (3/5 suites measured)", summary)
        local none = deal.shard({"name a", "name b"}, 1, 1, "case")
        assert(table.concat(none, ",") == "a,b")
    end,
}
