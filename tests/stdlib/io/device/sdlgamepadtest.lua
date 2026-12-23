-- io.gamepad on the SDL3 provider, against a live SDL3 library: the gamepad
-- subsystem starts with no video subsystem, and SDL3's gamepad events, pushed
-- into its queue, become slots and typed events. The first case assumes no pad
-- is attached to the machine. Without the library the cases are skipped, and
-- NUPP_REQUIRE_SDL3 makes that a failure.
local assertions = require("assert")
local gamepad = require("io.gamepad")
local bindings = require("nupp.runtime.bindings.gamepad")
local sdl = require("nupp.runtime.provider.sdl")
local sdlgamepad = require("nupp.runtime.provider.sdlgamepad")
local sdlruntime = require("nupp.runtime.provider.sdlruntime")

local M = {}

local function set(name)
    local value = os.getenv(name)
    return value ~= nil and value ~= ""
end

local function live()
    if not set("NUPP_SDL3_LIBRARY") then
        assert(not set("NUPP_REQUIRE_SDL3"), "NUPP_REQUIRE_SDL3 is set and NUPP_SDL3_LIBRARY is not")
        assertions.suite.skip("NUPP_SDL3_LIBRARY names no SDL3 library")
    end
end

function M.withNoPadAttachedItInitializesWithNoVideoSubsystemAndReportsNoPads()
    live()
    -- The provider the build binds is what `io.gamepad.open` uses unless a test
    -- installed the deterministic one, which another suite in this process may have.
    assert(bindings.provider == sdlgamepad.provider, "the build binds the SDL3 provider")
    local pads = bindings.provider.open()
    local ok, problem = pcall(function()
        assert(sdl.wasinit(sdl.INIT_VIDEO) == 0, "the video subsystem started")
        assert(sdl.wasinit(sdl.INIT_GAMEPAD) ~= 0, "the gamepad subsystem did not start")
        assert(sdlruntime.holds(sdl.INIT_GAMEPAD) == 1)
        assert(sdl.gethint(sdl.HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS) == "1", "pads must report while unfocused")
        assert(sdlruntime.windowlessowner() ~= nil, "the windowless pump runs while the handle is open")
        sdlruntime.pump()
        assert(#pads:slots() == 0)
    end)
    pads:close()
    if not ok then
        error(problem, 0)
    end
    assert(sdlruntime.holds(sdl.INIT_GAMEPAD) == 0, "closing releases the subsystem")
    assert(sdl.wasinit(sdl.INIT_GAMEPAD) == 0)
    assert(sdlruntime.windowlessowner() == nil, "closing the last handle stops the pump")
end

-- A backend with pads the test names: id to name. It records what it was asked.
local function backend(names)
    local fake = {opened = {}, closed = {}, axes = {}, buttons = {}}
    function fake.open(id)
        fake.opened[#fake.opened + 1] = id
        return names[id]
    end

    function fake.close(id)
        fake.closed[#fake.closed + 1] = id
    end

    function fake.axis(id, index)
        return fake.axes[id .. ":" .. index] or 0
    end

    function fake.button(id, index)
        return fake.buttons[id .. ":" .. index] or false
    end

    return fake
end

-- Runs `body` with the handle `provider` opens, and closes it however `body` ends,
-- so one failing case leaves nothing open for the next.
local function using(provider, body)
    local pads = provider.open()
    local ok, problem = pcall(body, pads)
    pads:close()
    if not ok then
        error(problem, 0)
    end
end

-- Pushes `event` and drains the queue, so its source has run when this returns.
local function deliver(event)
    sdl.pushevent(event)
    sdlruntime.pump()
end

local function added(id)
    return sdl.gamepaddeviceevent(sdl.EVENT_GAMEPAD_ADDED, id)
end

local function removed(id)
    return sdl.gamepaddeviceevent(sdl.EVENT_GAMEPAD_REMOVED, id)
end

function M.padsAreOpenedOnAddedAndClosedOnRemovedAndTakeTheLowestSlots()
    live()
    local fake = backend({[7] = "seven", [9] = "nine", [11] = "eleven"})
    using(sdlgamepad.create(fake), function(pads)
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
        deliver(added(7))
        deliver(added(9))
        assert(pads:get(1).name == "seven" and pads:get(2).name == "nine")
        deliver(added(7))
        assert(#pads:slots() == 2, "a pad already open is not opened again")
        deliver(removed(7))
        assert(pads:get(1) == nil and #fake.closed == 1 and fake.closed[1] == 7)
        deliver(added(11))
        assert(pads:get(1).name == "eleven", "a pad added after takes the freed slot")
        deliver(added(99))
        assert(#pads:slots() == 2, "a pad SDL3 refuses to open takes no slot")
        assert(
            table.concat(seen, ";") == "connected 1 seven;disconnected 1;connected 1 eleven",
            table.concat(seen, ";")
        )
    end)
    assert(#fake.closed == 3, "closing closes every pad still open")
end

function M.buttonAndAxisEventsBecomeTypedEventsAtTheSlotsAddress()
    live()
    local fake = backend({[7] = "seven", [9] = "nine"})
    using(sdlgamepad.create(fake), function(pads)
        deliver(added(7))
        deliver(added(9))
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
                seen[#seen + 1] = ("axis %d %s %.3f"):format(event.slot, event.axis, event.value)
            end,
            "axis"
        )
        fake.buttons["9:0"] = true
        deliver(sdl.gamepadbuttonevent(sdl.EVENT_GAMEPAD_BUTTON_DOWN, 9, 0))
        deliver(sdl.gamepadbuttonevent(sdl.EVENT_GAMEPAD_BUTTON_UP, 9, 25))
        deliver(sdl.gamepadaxisevent(9, 0, 16384))
        deliver(sdl.gamepadaxisevent(9, 1, -32768))
        deliver(sdl.gamepadaxisevent(9, 4, 32767))
        deliver(sdl.gamepadaxisevent(9, 5, -5))
        -- A button, an axis, a pad and a slot outside what is reported are dropped.
        deliver(sdl.gamepadbuttonevent(sdl.EVENT_GAMEPAD_BUTTON_DOWN, 9, 26))
        deliver(sdl.gamepadaxisevent(9, 6, 100))
        deliver(sdl.gamepadbuttonevent(sdl.EVENT_GAMEPAD_BUTTON_DOWN, 7, 1))
        deliver(sdl.gamepadbuttonevent(sdl.EVENT_GAMEPAD_BUTTON_DOWN, 123, 1))
        local expected = {
            "down 2 south",
            "up 2 misc6",
            "axis 2 leftX 0.500",
            "axis 2 leftY -1.000",
            "axis 2 leftTrigger 1.000",
            "axis 2 rightTrigger 0.000",
        }
        assert(table.concat(seen, ";") == table.concat(expected, ";"), table.concat(seen, ";"))
        assert(pads:get(2):button("south") and not pads:get(2):button("north"))
        fake.axes["9:1"] = -32768
        fake.axes["9:4"] = 16384
        assert(pads:get(2):axis("leftY") == -1 and math.abs(pads:get(2):axis("leftTrigger") - 0.5) < 0.001)
    end)
end

function M.aPadThatWasRemovedAnswersAtRest()
    live()
    local fake = backend({[7] = "seven"})
    using(sdlgamepad.create(fake), function(pads)
        deliver(added(7))
        local pad = pads:get(1)
        fake.buttons["7:0"] = true
        fake.axes["7:0"] = 32767
        assert(pad:button("south") and pad:axis("leftX") == 1)
        deliver(removed(7))
        assert(not pad:button("south") and pad:axis("leftX") == 0, "a closed pad is not read")
    end)
end

function M.theProviderRoutesOnlyTheGamepadEventsItReads()
    live()
    using(sdlgamepad.create(backend({})), function()
        assert(sdlruntime.dispatch(sdl.newevent(sdl.EVENT_GAMEPAD_AXIS_MOTION)))
        assert(sdlruntime.dispatch(sdl.newevent(sdl.EVENT_GAMEPAD_REMOVED)))
        -- `SDL_EVENT_GAMEPAD_REMAPPED`, the next gamepad event, is left to another
        -- source.
        assert(not sdlruntime.dispatch(sdl.newevent(sdl.EVENT_GAMEPAD_REMOVED + 1)))
    end)
end

function M.aSecondOpenWhileOneIsOpenRaises()
    live()
    local provider = sdlgamepad.create(backend({}))
    using(provider, function()
        local ok, problem = pcall(provider.open)
        assert(not ok and tostring(problem):has("already open"), tostring(problem))
    end)
    provider.open():close()
end

return M
