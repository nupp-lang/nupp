-- nupp.internal.metatable.weak: the standard library's weak tables, whose
-- mode is fixed when they are made.
local test = require("assert")
local metatable = require("nupp.internal.metatable")

local M = {}

local function count(entries)
    local n = 0
    for _ in pairs(entries) do
        n = n + 1
    end

    return n
end

local function collect()
    collectgarbage("collect")
    collectgarbage("collect")
end

-- Stores an entry nothing else holds. It is made in a frame of its own, so no
-- register of the caller's keeps it alive.
local function store(entries, key, value)
    if key == nil then
        key = {}
    end
    if value == nil then
        value = {}
    end
    entries[key] = value
end

function M.aWeakKeyIsCollectedAndAStrongOneKept()
    local labels = metatable.weak("k")
    local kept = {}
    labels[kept] = "kept"
    store(labels, nil, "dropped")
    collect()
    test.eq(count(labels), 1)
    test.eq(labels[kept], "kept")
end

function M.aWeakValueIsCollectedAndAStrongOneKept()
    local values = metatable.weak("v")
    local kept = {}
    store(values, 1, nil)
    values[2] = kept
    collect()
    test.eq(count(values), 1)
    test.eq(values[2], kept)
end

function M.aWeakKeyAndValueTableKeepsOnlyEntriesHeldBothWays()
    local pairsOf = metatable.weak("kv")
    local key, other, value = {}, {}, {}
    store(pairsOf, key, nil)
    store(pairsOf, nil, value)
    pairsOf[other] = value
    collect()
    test.eq(count(pairsOf), 1)
    test.eq(pairsOf[key], nil)
    test.eq(pairsOf[other], value)
end

function M.anEphemeronCycleIsCollected()
    local owners = metatable.weak("k")
    do
        local key = {}
        owners[key] = {key}
    end
    local kept = {}
    owners[kept] = {kept}
    collect()
    test.eq(count(owners), 1)
    test.eq(owners[kept][1], kept)
end

return M
