-- The SDL3 window provider. The cases that open a window need an SDL3 library:
-- NUPP_SDL3_LIBRARY names it, and without it they are skipped.
-- NUPP_REQUIRE_SDL3 makes that a failure. A host with no display server, or
-- with SDL_VIDEODRIVER=dummy, is the case they cover: opening must raise and
-- must not hang, and must leave nothing held.
local assert2 = require("assert")
local native = require("nupp.runtime.provider.nativewindow")
local sdl = require("nupp.runtime.provider.sdl")
local sdlruntime = require("nupp.runtime.provider.sdlruntime")
local surfaces = require("nupp.window.surfaces")
local video = require("nupp.runtime.provider.sdlvideo")
local window = require("io.window")

local regex = require("regex")
local REQUIREDPATTERN = regex.compile([[require[[:space:](,]*"([A-Za-z0-9._]+)"]])

local M = {}

local function rejects(body, message)
    local ok, problem = pcall(body)
    assert2(not ok, "expected rejection containing " .. message)
    assert2(tostring(problem):has(message), tostring(problem))
end

local function needsLibrary()
    local path = os.getenv("NUPP_SDL3_LIBRARY")
    if path == nil or path == "" then
        local required = os.getenv("NUPP_REQUIRE_SDL3")
        assert2(required == nil or required == "", "NUPP_REQUIRE_SDL3 is set and NUPP_SDL3_LIBRARY is not")
        assert2.suite.skip("NUPP_SDL3_LIBRARY names no SDL3 library")
    end
end

function M.eachVideoDriverGetsItsSurfaceSourceTag()
    assert2(native.platformtag("cocoa") == surfaces.METAL)
    assert2(native.platformtag("windows") == surfaces.WIN32)
    assert2(native.platformtag("x11") == surfaces.XLIB)
    assert2(native.platformtag("wayland") == surfaces.WAYLAND)
end

function M.aVideoDriverTheTableHasNoRowForIsRejected()
    rejects(
        function()
            native.platformtag("dummy")
        end,
        "dummy video driver has no surface source"
    )
    rejects(
        function()
            native.platformtag(nil)
        end,
        "has no surface source"
    )
    rejects(
        function()
            native.platformtag("offscreen")
        end,
        "offscreen"
    )
end

function M.logicalSizeIsThePixelSizeOverTheScaleRounded()
    assert2(native.logicalsize(200, 2.0) == 100)
    assert2(native.logicalsize(301, 2.0) == 151)
    assert2(native.logicalsize(100, 1.5) == 67)
end

-- The modules a program reaches from `entries` through literal `require`s
-- (`require "m"`, `require("m")` and `pcall(_G.require, "m")`) in the source tree.
local function closureOf(entries)
    local function read(name)
        local base = "src/" .. name:replace(".", "/")
        for _, path in ipairs({base .. ".nupp", base .. "/init.nupp", base .. ".lua", base .. "/init.lua"}) do
            local file = io.open(path, "rb")
            if file ~= nil then
                local text = file:read("*a")
                file:close()
                return text
            end
        end
    end

    local seen, pending = {}, {table.unpack(entries)}
    while #pending > 0 do
        local name = table.remove(pending)
        if not seen[name] then
            seen[name] = true
            local text = read(name)
            if text ~= nil then
                for requiredmatch in REQUIREDPATTERN:each(text) do
                    local required = requiredmatch:get(1)
                    pending[#pending + 1] = required
                end
            end
        end
    end

    return seen
end

local function reachesSdl3(seen)
    for name in pairs(seen) do
        if name:startswith("nupp.runtime.provider.sdl") or name == "nupp.runtime.provider.nativewindow" then
            return name
        end
    end
end

function M.aProgramThatOpensNoWindowKeepsSdl3OutOfItsPackageClosure()
    -- The closure walk must see the provider where a program requires io.window.
    assert2(reachesSdl3(closureOf({"io.window"})), "the walk does not reach the SDL3 provider from io.window")
    -- Every other io facade is a program that opens no window.
    for _, entry in ipairs({"io", "io.files", "io.net", "io.http", "io.cli", "io.gpu"}) do
        local reached = reachesSdl3(closureOf({entry}))
        assert2(reached == nil, entry .. " reaches " .. tostring(reached))
    end
end

function M.aProgramThatOpensNoWindowLoadsNoSdl3Library()
    assert2(not sdl.isopen(), "requiring io.window opened SDL3")
    assert2(sdlruntime.holds(sdl.INIT_VIDEO) == 0)
    assert2(window.close ~= nil)
end

-- Whether this host has no display server for SDL3 to open a window on.
local function hasNoDisplay()
    if os.getenv("SDL_VIDEODRIVER") == "dummy" then
        return true
    end
    -- `/proc/version` is there on Linux and on no other host this runs on.
    local proc = io.open("/proc/version", "rb")
    local linux = proc ~= nil
    if proc ~= nil then
        proc:close()
    end
    local shown = (os.getenv("DISPLAY") or "") ~= "" or (os.getenv("WAYLAND_DISPLAY") or "") ~= ""

    return linux and not shown
end

function M.openRaisesWithoutAPresentableDisplayAndRegistersASourceWithOne()
    needsLibrary()
    local started = os.monotonic()
    local ok, problem = pcall(native.provider.open, {})
    assert2(os.monotonic() - started < 30000, "open did not return promptly")
    if ok then
        assert2(not hasNoDisplay(), "a window opened where no display server can present")
        -- SDL3's floats are C floats: read as doubles they decode as tiny
        -- numbers, the logical size is infinite and frames never come.
        local opened = problem
        assert2(opened.scale >= 1 and opened.scale <= 8, "display scale " .. tostring(opened.scale))
        assert2(math.abs(opened.width - 800) <= 1, "logical width " .. tostring(opened.width))
        local hertz = video.refreshrate(opened.handle)
        assert2(hertz == nil or (hertz >= 1 and hertz <= 1000), "refresh rate " .. tostring(hertz))
        -- A host with a display: the source carries the running driver's tag,
        -- and closing the window gives back everything it held.
        local lease = surfaces.acquire()
        assert2(lease ~= nil, "an open window registered no surface source")
        assert2(
            lease.source.platform == native.platformtag(video.currentdriver()),
            "the source has another driver's tag"
        )
        lease:close()
        window.close(problem)
        assert2(sdlruntime.holds(sdl.INIT_VIDEO) == 0, "closing kept the video subsystem")
        assert2(surfaces.acquire() == nil, "closing left a surface source")
        return
    end
    local text = tostring(problem)
    if os.getenv("SDL_VIDEODRIVER") == "dummy" then
        -- A window was created and then refused: the driver has no surface source.
        assert2(text:has("dummy video driver has no surface source"), text)
    else
        assert2(text:has("could not initialize subsystems"), text)
    end
    -- And a second open fails the same way, so the first one cleaned up.
    local again, second = pcall(native.provider.open, {})
    assert2(not again and tostring(second) == text, tostring(second))
    assert2(sdlruntime.holds(sdl.INIT_VIDEO) == 0, "a failed open kept the video subsystem")
    assert2(surfaces.acquire() == nil, "a failed open left a surface source")
end

-- Runs `body` with the video calls and the event route replaced, then puts them back.
-- The fake driver is Metal's, the one that makes a view the open must also undo.
local function withFakeVideo(replaced, body)
    local saved = {}

    local function replace(owner, name, value)
        saved[#saved + 1] = {owner, name, owner[name]}
        owner[name] = value
    end

    local log = {}
    replace(video, "currentdriver", function()
        return "cocoa"
    end)
    replace(video, "createwindow", function()
        return 42
    end)
    replace(video, "pixelsize", function()
        return 200, 100
    end)
    replace(video, "displayscale", function()
        return 2.0
    end)
    replace(video, "refreshrate", function()
        return nil
    end)
    replace(video, "windowid", function()
        return 7
    end)
    replace(video, "metalview", function()
        return 1, 2, "view"
    end)
    replace(video, "destroymetalview", function(view)
        log[#log + 1] = "view:" .. tostring(view)
    end)
    replace(video, "destroywindow", function(handle)
        log[#log + 1] = "window:" .. tostring(handle)
    end)
    -- The video subsystem is counted, not started: these cases need no display.
    local held = 0
    replace(sdlruntime, "acquire", function()
        held = held + 1
    end)
    replace(sdlruntime, "release", function()
        held = held - 1
    end)
    replace(sdlruntime, "holds", function()
        return held
    end)
    for name, value in pairs(replaced) do
        replace(sdlruntime, name, value)
    end
    local ok, problem = pcall(body, log)
    for index = #saved, 1, -1 do
        local record = saved[index]
        record[1][record[2]] = record[3]
    end
    assert2(ok, tostring(problem))
end

function M.openFailingAfterTheViewExistsDestroysTheViewThenTheWindow()
    withFakeVideo({}, function(log)
        -- A source is already registered, so registering this window raises.
        local held = surfaces.register(surfaces.Source(surfaces.METAL, 1, 2, 0, "held"), {
            destroyWindow = function()
            end,
        })
        local ok, problem = pcall(native.provider.open, {})
        held:unregister()
        assert2(not ok and tostring(problem):has("already registered"), tostring(problem))
        assert2(table.concat(log, ",") == "view:view,window:42", table.concat(log, ","))
        assert2(sdlruntime.holds(sdl.INIT_VIDEO) == 0, "a failed open kept the video subsystem")
    end)
end

function M.openFailingWhenTheEventRouteRaisesUndoesTheRegistration()
    withFakeVideo(
        {
            route = function()
                error("route refused", 0)
            end
        },
        function(log)
            local ok, problem = pcall(native.provider.open, {})
            assert2(not ok and tostring(problem) == "route refused", tostring(problem))
            assert2(
                table.concat(log, ",") == "view:view,window:42",
                "the view then the window are destroyed once: " .. table.concat(log, ",")
            )
            assert2(surfaces.acquire() == nil, "a failed open left its registration")
            assert2(sdlruntime.holds(sdl.INIT_VIDEO) == 0, "a failed open kept the video subsystem")
            -- Nothing is left in the registry, so a later source registers.
            surfaces.register(surfaces.Source(surfaces.METAL, 1, 2, 0, "later"), {
                destroyWindow = function()
                end,
            }):unregister()
        end
    )
end

return M
