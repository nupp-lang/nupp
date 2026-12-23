-- io.gamepad on the deterministic provider: the slot table, the typed events at
-- a slot's address, the level queries, and the handle's lifecycle. No SDL3
-- library is needed.
local assertions = require("assert")
local gamepad = require("io.gamepad")
local testprovider = require("io.gamepad.internal.testprovider")
local slottable = require("nupp.gamepad.table")
local lanes = require("nupp.runtime.workerlanes")

local regex = require("regex")
local REQUIREDPATTERN = regex.compile([[require\("([A-Za-z0-9.]+)"\)]])

local M = {}

local function rejects(body, message)
    local ok, problem = pcall(body)
    assertions(not ok, "expected rejection containing " .. message)
    assertions(tostring(problem):has(message), tostring(problem))
end

local function opened()
    local controller = testprovider.install()
    local pads = gamepad.open()
    return controller, pads
end

function M.aPadAddedTakesTheLowestFreeSlotAndARemovedPadFreesIt()
    local controller, pads = opened()
    assertions(#pads:slots() == 0)
    assertions(controller:add("first") == 1)
    assertions(controller:add("second") == 2)
    assertions(controller:add("third") == 3)
    controller:remove(2)
    local slots = pads:slots()
    assertions(#slots == 2 and slots[1] == 1 and slots[2] == 3, table.concat(slots, ","))
    assertions(pads:get(2) == nil, "a removed pad leaves its slot empty")
    assertions(controller:add("fourth") == 2, "a pad added after takes the freed slot")
    assertions(controller:add("fifth") == 4)
    controller:remove(1)
    assertions(controller:add("sixth") == 1, "the lowest freed slot wins")
    assertions(pads:get(2).name == "fourth" and pads:get(2).slot == 2)
    pads:close()
end

function M.connectionsArriveAsEventsAtTheSlotsAddress()
    local controller, pads = opened()
    local seen = {}
    pads.events:observe(
        1,
        gamepad.Connected,
        function(event)
            seen[#seen + 1] = "connected " .. event.slot .. " " .. event.name
        end,
        "connected"
    )
    pads.events:observe(
        1,
        gamepad.Disconnected,
        function(event)
            seen[#seen + 1] = "disconnected " .. event.slot
        end,
        "disconnected"
    )
    controller:add("one")
    controller:add("two")
    controller:remove(1)
    controller:add("three")
    assertions(#seen == 3, "slot 2 is another address: " .. table.concat(seen, "; "))
    assertions(seen[1] == "connected 1 one", seen[1])
    assertions(seen[2] == "disconnected 1", seen[2])
    assertions(seen[3] == "connected 1 three", seen[3])
    pads:close()
end

function M.buttonAndAxisChangesArriveAsTypedEventsAtTheSlotsAddress()
    local controller, pads = opened()
    controller:add("one")
    controller:add("two")
    local seen = {}
    pads.events:observe(
        2,
        gamepad.ButtonDown,
        function(event)
            seen[#seen + 1] = "down " .. event.slot .. " " .. event.button
        end,
        "down"
    )
    pads.events:observe(
        2,
        gamepad.ButtonUp,
        function(event)
            seen[#seen + 1] = "up " .. event.slot .. " " .. event.button
        end,
        "up"
    )
    pads.events:observe(
        2,
        gamepad.AxisMoved,
        function(event)
            seen[#seen + 1] = "axis " .. event.slot .. " " .. event.axis .. " " .. event.value
        end,
        "axis"
    )
    controller:press(2, "south")
    controller:move(2, "leftX", 0.5)
    controller:release(2, "south")
    controller:press(1, "north")
    controller:move(1, "rightY", -1)
    assertions(#seen == 3, "only the observed slot's events arrive: " .. table.concat(seen, "; "))
    assertions(
        seen[1] == "down 2 south" and seen[2] == "axis 2 leftX 0.5" and seen[3] == "up 2 south",
        table.concat(seen, "; ")
    )
    pads:close()
end

function M.levelQueriesAnswerTheLastValue()
    local controller, pads = opened()
    controller:add("one")
    controller:add("two")
    local pad = pads:get(1)
    assertions(pad:axis("leftX") == 0 and not pad:button("south"), "a new pad rests")
    controller:move(1, "leftX", 0.25)
    controller:move(1, "leftX", -0.75)
    controller:press(1, "south")
    controller:press(1, "start")
    controller:release(1, "start")
    assertions(pad:axis("leftX") == -0.75, "the last value, not the first")
    assertions(pad:button("south") and not pad:button("start"))
    assertions(pads:get(2):axis("leftX") == 0 and not pads:get(2):button("south"), "another slot is untouched")
    pads:close()
end

function M.aPadAddedInAFreedSlotStartsAtRest()
    local controller, pads = opened()
    controller:add("one")
    controller:press(1, "east")
    controller:move(1, "leftTrigger", 1)
    controller:remove(1)
    controller:add("again")
    local pad = pads:get(1)
    assertions(pad.name == "again" and not pad:button("east") and pad:axis("leftTrigger") == 0)
    pads:close()
end

function M.closingTheHandleReleasesWhatTheProviderHeldOnce()
    local released = 0
    local handle = slottable.open(slottable.create(), function()
        released = released + 1
    end)
    handle:close()
    assertions(released == 1)
end

function M.openFromAWorkerRaises()
    testprovider.install()
    local inworker = lanes.inworker
    lanes.inworker = function()
        return true
    end
    local ok, problem = pcall(gamepad.open)
    lanes.inworker = inworker
    assertions(not ok and tostring(problem):has("main thread"), tostring(problem))
end

function M.theControllerRefusesToSteerBeforeAnOpen()
    local controller = testprovider.install()
    rejects(
        function()
            controller:add("early")
        end,
        "no io.gamepad.open has run"
    )
end

-- The modules a program that requires `entries` loads, read from the
-- `require("...")` calls in src/. A module is src/a/b.nupp or src/a/b/init.nupp.
local function closure(entries)
    local seen, queue = {}, {}
    for _, name in ipairs(entries) do
        queue[#queue + 1] = name
    end
    while #queue > 0 do
        local name = table.remove(queue)
        if not seen[name] then
            seen[name] = true
            local path = "src/" .. name:replace(".", "/")
            local file = io.open(path .. ".nupp", "rb") or io.open(path .. "/init.nupp", "rb")
            if file ~= nil then
                local text = file:read("*a")
                file:close()
                for requiredmatch in REQUIREDPATTERN:each(text) do
                    local required = requiredmatch:get(1)
                    queue[#queue + 1] = required
                end
            end
        end
    end

    return seen
end

function M.aProgramThatUsesNoPadKeepsTheGamepadAndSdl3OutOfItsPackageClosure()
    local without = closure({"events", "nupp.tasks", "io.window", "nupp.window.registry"})
    assertions(without["nupp.window.types"], "the closure walk found the window modules")
    for _, name in ipairs({"io.gamepad", "nupp.gamepad.table", "nupp.runtime.provider.sdlgamepad"}) do
        assertions(not without[name], name .. " is in the closure of a program that uses no pad")
    end
    assertions(
        not closure({
            "events",
            "nupp.tasks"
        })["nupp.runtime.provider.sdl"],
        "SDL3's bindings are in a plain program's closure"
    )
    local with = closure({"io.gamepad"})
    for _, name in ipairs({"nupp.gamepad.table", "nupp.runtime.provider.sdlgamepad", "nupp.runtime.provider.sdl"}) do
        assertions(with[name], name .. " is not in the closure of a program that uses io.gamepad")
    end
end

return M
